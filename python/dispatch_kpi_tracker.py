"""
dispatch_kpi_tracker.py
=======================
Queries the database for daily KPI snapshots, detects anomalies
(DCPO spikes, defect rate surges, partner reliability drops), and
prints a Rich-formatted report to stdout.

Can be scheduled via cron or Airflow for automated daily monitoring.

Run:
    python python/dispatch_kpi_tracker.py
"""

import os
import logging
from datetime import date, timedelta
from typing import Optional

import pandas as pd
from dotenv import load_dotenv
from rich.console import Console
from rich.table import Table
from rich.panel import Panel
from rich import box

try:
    import psycopg2
    import psycopg2.extras
    DB_AVAILABLE = True
except ImportError:
    DB_AVAILABLE = False

load_dotenv()
log = logging.getLogger(__name__)
console = Console()

ANOMALY_THRESHOLD = float(os.getenv("ANOMALY_THRESHOLD", 0.15))


# ---------------------------------------------------------------------------
# DB helpers
# ---------------------------------------------------------------------------
def get_conn():
    if not DB_AVAILABLE:
        raise RuntimeError("psycopg2 not installed.")
    return psycopg2.connect(
        host=os.getenv("DB_HOST", "localhost"),
        port=int(os.getenv("DB_PORT", 5432)),
        dbname=os.getenv("DB_NAME", "delivery_ops"),
        user=os.getenv("DB_USER", "postgres"),
        password=os.getenv("DB_PASSWORD", ""),
    )


def query_df(conn, sql: str, params=None) -> pd.DataFrame:
    return pd.read_sql(sql, conn, params=params)


# ---------------------------------------------------------------------------
# KPI Queries
# ---------------------------------------------------------------------------
DCPO_TREND_SQL = """
SELECT
    report_date,
    warehouse_id,
    dcpo,
    net_dcpo,
    dcpo_7d_avg,
    dcpo_wow_pct_change,
    dcpo_anomaly_flag,
    total_orders,
    batch_rate
FROM v_dcpo_trend_7d
WHERE report_date >= CURRENT_DATE - 14
ORDER BY report_date DESC, warehouse_id;
"""

DEFECT_SQL = """
SELECT
    report_date,
    warehouse_id,
    dispatch_type,
    cancellation_rate,
    dnr_rate,
    total_defect_rate,
    total_defect_cost,
    defect_flag
FROM v_defect_anomaly_detection
WHERE report_date >= CURRENT_DATE - 7
ORDER BY report_date DESC, total_defect_rate DESC;
"""

PARTNER_ALERT_SQL = """
SELECT
    report_date,
    partner_id,
    warehouse_id,
    orders,
    daily_reliability,
    baseline_reliability,
    reliability_delta,
    alert_level
FROM v_3pd_reliability_alerts
WHERE report_date >= CURRENT_DATE - 7
ORDER BY alert_level, report_date DESC;
"""

FEE_SQL = """
SELECT
    report_date,
    warehouse_id,
    SUM(total_fee_revenue)           AS total_fee_revenue,
    ROUND(AVG(fee_cost_offset_rate), 4) AS avg_fee_offset_rate,
    ROUND(AVG(priority_fee_attach_rate), 4) AS priority_fee_attach_rate,
    ROUND(AVG(net_dcpo), 4)          AS avg_net_dcpo
FROM v_fee_revenue_daily
WHERE report_date >= CURRENT_DATE - 7
GROUP BY 1, 2
ORDER BY 1 DESC, 2;
"""


# ---------------------------------------------------------------------------
# Display helpers
# ---------------------------------------------------------------------------
def flag_style(flag: str) -> str:
    return {
        "SPIKE": "bold red",
        "DIP": "bold cyan",
        "NORMAL": "green",
        "CRITICAL": "bold red",
        "WARNING": "yellow",
        "OK": "green",
        "ANOMALY": "bold red",
        "ELEVATED": "yellow",
    }.get(flag, "white")


def pct(val: Optional[float]) -> str:
    if val is None:
        return "—"
    return f"{val * 100:.2f}%"


def dollar(val: Optional[float]) -> str:
    if val is None:
        return "—"
    return f"${val:.4f}"


# ---------------------------------------------------------------------------
# Report sections
# ---------------------------------------------------------------------------
def print_dcpo_table(df: pd.DataFrame):
    table = Table(title="📦 DCPO & Dispatch Trend (Last 14 Days)", box=box.SIMPLE_HEAVY)
    table.add_column("Date",         style="dim")
    table.add_column("Warehouse",    style="bold")
    table.add_column("DCPO",         justify="right")
    table.add_column("Net DCPO",     justify="right")
    table.add_column("7d Avg DCPO",  justify="right")
    table.add_column("WoW Δ",        justify="right")
    table.add_column("Batch Rate",   justify="right")
    table.add_column("Status",       justify="center")

    for _, row in df.iterrows():
        wow = row.get("dcpo_wow_pct_change")
        wow_str = f"{wow*100:+.2f}%" if wow is not None else "—"
        flag    = row.get("dcpo_anomaly_flag", "NORMAL")
        table.add_row(
            str(row["report_date"]),
            row["warehouse_id"],
            dollar(row.get("dcpo")),
            dollar(row.get("net_dcpo")),
            dollar(row.get("dcpo_7d_avg")),
            wow_str,
            pct(row.get("batch_rate")),
            f"[{flag_style(flag)}]{flag}[/]",
        )

    console.print(table)


def print_defect_table(df: pd.DataFrame):
    if df.empty:
        console.print("[green]✅ No defect anomalies in the last 7 days.[/green]")
        return

    table = Table(title="🚨 Defect Anomalies (Last 7 Days)", box=box.SIMPLE_HEAVY)
    table.add_column("Date",          style="dim")
    table.add_column("Warehouse",     style="bold")
    table.add_column("Dispatch Type")
    table.add_column("Cancel Rate",   justify="right")
    table.add_column("DNR Rate",      justify="right")
    table.add_column("Defect Rate",   justify="right")
    table.add_column("Defect Cost",   justify="right")
    table.add_column("Flag",          justify="center")

    for _, row in df.iterrows():
        flag = row.get("defect_flag", "NORMAL")
        table.add_row(
            str(row["report_date"]),
            row["warehouse_id"],
            row["dispatch_type"],
            pct(row.get("cancellation_rate")),
            pct(row.get("dnr_rate")),
            pct(row.get("total_defect_rate")),
            f"${row.get('total_defect_cost', 0):,.2f}",
            f"[{flag_style(flag)}]{flag}[/]",
        )

    console.print(table)


def print_partner_table(df: pd.DataFrame):
    if df.empty:
        console.print("[green]✅ All 3PD partners performing within baseline.[/green]")
        return

    table = Table(title="🚚 3PD Partner Reliability Alerts (Last 7 Days)", box=box.SIMPLE_HEAVY)
    table.add_column("Date",          style="dim")
    table.add_column("Partner",       style="bold")
    table.add_column("Warehouse")
    table.add_column("Orders",        justify="right")
    table.add_column("Reliability",   justify="right")
    table.add_column("Baseline",      justify="right")
    table.add_column("Δ vs Baseline", justify="right")
    table.add_column("Alert",         justify="center")

    for _, row in df.iterrows():
        level = row.get("alert_level", "OK")
        delta = row.get("reliability_delta", 0)
        delta_str = f"{delta*100:+.2f}%"
        table.add_row(
            str(row["report_date"]),
            row["partner_id"],
            row["warehouse_id"],
            str(int(row.get("orders", 0))),
            pct(row.get("daily_reliability")),
            pct(row.get("baseline_reliability")),
            delta_str,
            f"[{flag_style(level)}]{level}[/]",
        )

    console.print(table)


def print_fee_table(df: pd.DataFrame):
    table = Table(title="💰 Fee Revenue Summary (Last 7 Days)", box=box.SIMPLE_HEAVY)
    table.add_column("Date",              style="dim")
    table.add_column("Warehouse",         style="bold")
    table.add_column("Fee Revenue",       justify="right")
    table.add_column("Fee Offset Rate",   justify="right")
    table.add_column("Priority Attach",   justify="right")
    table.add_column("Net DCPO",          justify="right")

    for _, row in df.iterrows():
        table.add_row(
            str(row["report_date"]),
            row["warehouse_id"],
            f"${row.get('total_fee_revenue', 0):,.2f}",
            pct(row.get("avg_fee_offset_rate")),
            pct(row.get("priority_fee_attach_rate")),
            dollar(row.get("avg_net_dcpo")),
        )

    console.print(table)


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
def run_tracker():
    console.print(Panel.fit(
        f"[bold]Delivery Operations KPI Tracker[/bold]\n"
        f"Run date: {date.today()}  |  Anomaly threshold: {ANOMALY_THRESHOLD:.0%}",
        style="bold blue"
    ))

    try:
        conn = get_conn()
        dcpo_df    = query_df(conn, DCPO_TREND_SQL)
        defect_df  = query_df(conn, DEFECT_SQL)
        partner_df = query_df(conn, PARTNER_ALERT_SQL)
        fee_df     = query_df(conn, FEE_SQL)
        conn.close()
    except Exception as exc:
        console.print(f"[red]DB connection failed: {exc}[/red]")
        console.print("[yellow]Running in demo mode with sample data...[/yellow]")
        dcpo_df, defect_df, partner_df, fee_df = _demo_data()

    print_dcpo_table(dcpo_df)
    console.print()
    print_defect_table(defect_df)
    console.print()
    print_partner_table(partner_df)
    console.print()
    print_fee_table(fee_df)

    # Summary line
    n_anomalies = (
        (dcpo_df.get("dcpo_anomaly_flag", pd.Series()) == "SPIKE").sum()
        + len(defect_df)
        + len(partner_df[partner_df.get("alert_level", "") == "CRITICAL"])
        if not dcpo_df.empty else 0
    )
    console.print(Panel.fit(
        f"[bold]{'🚨 ' + str(n_anomalies) + ' anomalies detected — review recommended.' if n_anomalies else '✅ All KPIs within normal range.'}[/bold]",
        style="red" if n_anomalies else "green"
    ))


def _demo_data():
    """Returns minimal DataFrames when DB is unavailable."""
    dcpo_df = pd.DataFrame([
        {"report_date": date.today() - timedelta(i), "warehouse_id": "WH_MIA",
         "dcpo": 6.20 + i * 0.05, "net_dcpo": 5.80, "dcpo_7d_avg": 6.10,
         "dcpo_wow_pct_change": 0.02, "dcpo_anomaly_flag": "NORMAL",
         "total_orders": 1200, "batch_rate": 0.42}
        for i in range(5)
    ])
    defect_df = pd.DataFrame([
        {"report_date": date.today() - timedelta(1), "warehouse_id": "WH_PHL",
         "dispatch_type": "3pd", "cancellation_rate": 0.065, "dnr_rate": 0.028,
         "total_defect_rate": 0.093, "total_defect_cost": 1240.50, "defect_flag": "ANOMALY"}
    ])
    partner_df = pd.DataFrame([
        {"report_date": date.today(), "partner_id": "uber_direct",
         "warehouse_id": "WH_ATL", "orders": 180, "daily_reliability": 0.88,
         "baseline_reliability": 0.94, "reliability_delta": -0.06, "alert_level": "CRITICAL"}
    ])
    fee_df = pd.DataFrame([
        {"report_date": date.today() - timedelta(i), "warehouse_id": "WH_MIA",
         "total_fee_revenue": 3400.00, "avg_fee_offset_rate": 0.31,
         "priority_fee_attach_rate": 0.28, "avg_net_dcpo": 4.35}
        for i in range(5)
    ])
    return dcpo_df, defect_df, partner_df, fee_df


if __name__ == "__main__":
    run_tracker()
