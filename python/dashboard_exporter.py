"""
dashboard_exporter.py
=====================
Queries the analytics database, formats results as Looker-compatible
JSON exports, and writes them to the data/ output directory.

Also serves as a lightweight validation layer — checks that all KPI
values are within expected bounds before export.

Run:
    python python/dashboard_exporter.py
"""

import os
import json
import logging
from datetime import date, timedelta
from pathlib import Path

import pandas as pd
from dotenv import load_dotenv
from rich.console import Console
from rich.table import Table
from rich import box

load_dotenv()
log     = logging.getLogger(__name__)
console = Console()

OUTPUT_DIR = Path(os.getenv("OUTPUT_DIR", "./data"))
OUTPUT_DIR.mkdir(parents=True, exist_ok=True)

# ---------------------------------------------------------------------------
# Expected KPI bounds (for validation before export)
# ---------------------------------------------------------------------------
KPI_BOUNDS = {
    "dcpo":              (2.00,  15.00),
    "net_dcpo":          (0.50,  12.00),
    "batch_rate":        (0.10,   0.80),
    "cancellation_rate": (0.005,  0.15),
    "dnr_rate":          (0.002,  0.10),
    "defect_rate":       (0.005,  0.20),
    "fee_cost_offset_rate": (0.0, 0.70),
}


# ---------------------------------------------------------------------------
# DB
# ---------------------------------------------------------------------------
def get_conn():
    import psycopg2
    return psycopg2.connect(
        host=os.getenv("DB_HOST", "localhost"),
        port=int(os.getenv("DB_PORT", 5432)),
        dbname=os.getenv("DB_NAME", "delivery_ops"),
        user=os.getenv("DB_USER", "postgres"),
        password=os.getenv("DB_PASSWORD", ""),
    )


def query_df(conn, sql: str) -> pd.DataFrame:
    return pd.read_sql(sql, conn)


# ---------------------------------------------------------------------------
# Export queries
# ---------------------------------------------------------------------------
DISPATCH_EXPORT_SQL = """
SELECT
    snapshot_date,
    warehouse_id,
    total_orders,
    completed_orders,
    cancelled_orders,
    dnr_orders,
    batched_orders,
    own_fleet_orders,
    third_party_orders,
    dcpo,
    net_delivery_cost,
    batch_rate,
    cancellation_rate,
    dnr_rate,
    defect_rate,
    total_fee_revenue,
    fee_revenue_per_order
FROM daily_kpi_snapshot
WHERE snapshot_date >= CURRENT_DATE - 30
ORDER BY snapshot_date DESC, warehouse_id;
"""

PARTNER_EXPORT_SQL = """
SELECT
    week_start,
    partner_id,
    warehouse_id,
    total_dispatched,
    completed,
    reliability_rate,
    avg_cost_per_completed,
    true_cost_per_delivery,
    avg_distance_miles
FROM v_3pd_partner_summary
WHERE week_start >= CURRENT_DATE - 60
ORDER BY week_start DESC, partner_id;
"""

EXPERIMENT_EXPORT_SQL = """
SELECT
    experiment_name,
    domain,
    primary_metric,
    control_orders + treatment_orders AS total_sample,
    dcpo_lift_pct,
    cancel_rate_lift,
    fee_lift_abs,
    batch_rate_lift,
    recommendation
FROM v_experiment_lift
ORDER BY ABS(dcpo_lift_pct) DESC NULLS LAST;
"""

DEFECT_EXPORT_SQL = """
SELECT
    week_start,
    warehouse_id,
    root_cause,
    cancellation_count,
    pct_of_warehouse_cancellations,
    total_defect_cost,
    avg_defect_cost_per_cancellation
FROM v_cancellation_root_cause
WHERE week_start >= CURRENT_DATE - 60
ORDER BY week_start DESC, cancellation_count DESC;
"""


# ---------------------------------------------------------------------------
# Validation
# ---------------------------------------------------------------------------
def validate_df(df: pd.DataFrame, label: str) -> bool:
    issues = []
    for col, (lo, hi) in KPI_BOUNDS.items():
        if col not in df.columns:
            continue
        bad = df[(df[col] < lo) | (df[col] > hi)]
        if not bad.empty:
            issues.append(f"  {col}: {len(bad)} rows outside [{lo}, {hi}]")
    if issues:
        console.print(f"[yellow]⚠️  Validation warnings for {label}:[/yellow]")
        for issue in issues:
            console.print(f"[yellow]{issue}[/yellow]")
        return False
    return True


# ---------------------------------------------------------------------------
# Demo data (no DB required)
# ---------------------------------------------------------------------------
def demo_dispatch_df() -> pd.DataFrame:
    import numpy as np
    np.random.seed(99)
    warehouses = ["WH_ATL", "WH_MIA", "WH_PHL", "WH_NYC", "WH_CHI"]
    rows = []
    for i in range(30):
        for wh in warehouses:
            d = date.today() - timedelta(days=i)
            orders = int(np.random.normal(1600, 200))
            cancel = int(orders * np.random.uniform(0.03, 0.055))
            dnr    = int(orders * np.random.uniform(0.015, 0.030))
            compl  = orders - cancel - dnr
            batched= int(compl * np.random.uniform(0.35, 0.50))
            tpo    = int(orders * 0.32)
            rows.append({
                "snapshot_date":       d,
                "warehouse_id":        wh,
                "total_orders":        orders,
                "completed_orders":    compl,
                "cancelled_orders":    cancel,
                "dnr_orders":          dnr,
                "batched_orders":      batched,
                "own_fleet_orders":    orders - tpo,
                "third_party_orders":  tpo,
                "dcpo":                round(np.random.uniform(5.80, 7.20), 4),
                "net_delivery_cost":   round(orders * np.random.uniform(4.00, 5.50), 2),
                "batch_rate":          round(batched / compl, 4),
                "cancellation_rate":   round(cancel / orders, 4),
                "dnr_rate":            round(dnr / orders, 4),
                "defect_rate":         round((cancel + dnr) / orders, 4),
                "total_fee_revenue":   round(compl * np.random.uniform(1.00, 1.50), 2),
                "fee_revenue_per_order": round(np.random.uniform(1.00, 1.50), 4),
            })
    return pd.DataFrame(rows)


# ---------------------------------------------------------------------------
# Export pipeline
# ---------------------------------------------------------------------------
def export_dataset(df: pd.DataFrame, filename: str, label: str):
    validate_df(df, label)

    # Write JSON (Looker-compatible)
    json_path = OUTPUT_DIR / f"{filename}.json"
    df.to_json(json_path, orient="records", date_format="iso", indent=2)

    # Write CSV (Excel / Sheets compatible)
    csv_path  = OUTPUT_DIR / f"{filename}.csv"
    df.to_csv(csv_path, index=False)

    console.print(f"[green]✅ {label}[/green] → {json_path} | {csv_path} ({len(df)} rows)")


def run_export(use_demo: bool = False):
    console.print("[bold]Delivery Operations Dashboard Exporter[/bold]\n")

    if use_demo:
        console.print("[yellow]Running in demo mode (no DB required)[/yellow]\n")
        dispatch_df = demo_dispatch_df()
        export_dataset(dispatch_df, "dispatch_kpis", "Dispatch KPI Snapshot (30d)")

        # Write a compact summary JSON for Looker embed
        summary = {
            "generated_at": date.today().isoformat(),
            "coverage_days": 30,
            "warehouses":   dispatch_df["warehouse_id"].unique().tolist(),
            "avg_dcpo":     round(float(dispatch_df["dcpo"].mean()), 4),
            "avg_batch_rate": round(float(dispatch_df["batch_rate"].mean()), 4),
            "avg_cancel_rate": round(float(dispatch_df["cancellation_rate"].mean()), 4),
            "avg_dnr_rate":  round(float(dispatch_df["dnr_rate"].mean()), 4),
            "total_fee_revenue_30d": round(float(dispatch_df["total_fee_revenue"].sum()), 2),
        }
        summary_path = OUTPUT_DIR / "dashboard_summary.json"
        summary_path.write_text(json.dumps(summary, indent=2))
        console.print(f"[green]✅ Dashboard Summary[/green] → {summary_path}")
        console.print(f"\n[bold]Summary:[/bold]")
        console.print(json.dumps(summary, indent=2))
        return

    try:
        conn = get_conn()
        dispatch_df  = query_df(conn, DISPATCH_EXPORT_SQL)
        partner_df   = query_df(conn, PARTNER_EXPORT_SQL)
        defect_df    = query_df(conn, DEFECT_EXPORT_SQL)
        conn.close()

        export_dataset(dispatch_df, "dispatch_kpis",    "Dispatch KPI Snapshot")
        export_dataset(partner_df,  "partner_metrics",  "3PD Partner Metrics")
        export_dataset(defect_df,   "defect_root_cause","Defect Root Cause")

    except Exception as exc:
        console.print(f"[red]DB error: {exc}[/red]")
        console.print("[yellow]Falling back to demo mode...[/yellow]")
        run_export(use_demo=True)
        return

    console.print("\n[bold green]Export complete. Files ready for Looker ingestion.[/bold green]")


if __name__ == "__main__":
    run_export(use_demo=True)
