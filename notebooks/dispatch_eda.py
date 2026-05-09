"""
dispatch_eda.py
===============
Exploratory Data Analysis for Delivery Operations.
Generates matplotlib visualizations for:
  - DCPO distribution by warehouse
  - Defect rate trends
  - 3PD vs own fleet cost comparison
  - Fee revenue vs batch rate correlation
  - A/B experiment power analysis

Outputs PNG charts to data/charts/.
Run:
    python notebooks/dispatch_eda.py
"""

import os
import logging
from pathlib import Path
from datetime import date, timedelta

import numpy as np
import pandas as pd
import matplotlib.pyplot as plt
import matplotlib.ticker as mticker
import seaborn as sns
from dotenv import load_dotenv

load_dotenv()
logging.basicConfig(level=logging.INFO)
log = logging.getLogger(__name__)

CHART_DIR = Path("./data/charts")
CHART_DIR.mkdir(parents=True, exist_ok=True)

# Seaborn theme
sns.set_theme(style="whitegrid", palette="Set2")
COLORS = sns.color_palette("Set2", 8)

WAREHOUSES = ["WH_ATL", "WH_MIA", "WH_PHL", "WH_NYC", "WH_CHI"]

# ---------------------------------------------------------------------------
# Generate synthetic demo data (mirrors what the DB would return)
# ---------------------------------------------------------------------------
def make_dispatch_df(n_days=60, seed=42) -> pd.DataFrame:
    np.random.seed(seed)
    rows = []
    for i in range(n_days):
        d = date.today() - timedelta(days=n_days - i)
        for wh in WAREHOUSES:
            orders = int(np.random.normal(1_600, 220))
            dcpo   = round(np.clip(np.random.normal(6.35, 0.60), 4.0, 10.0), 4)
            rows.append({
                "date":              d,
                "warehouse_id":      wh,
                "total_orders":      max(orders, 200),
                "dcpo":              dcpo,
                "batch_rate":        round(np.clip(np.random.normal(0.42, 0.07), 0.20, 0.70), 4),
                "cancellation_rate": round(np.clip(np.random.normal(0.040, 0.010), 0.005, 0.12), 4),
                "dnr_rate":          round(np.clip(np.random.normal(0.020, 0.006), 0.002, 0.06), 4),
                "fee_per_order":     round(np.clip(np.random.normal(1.18, 0.25), 0.0, 3.0), 4),
                "dispatch_type":     np.random.choice(["own_fleet", "3pd"], p=[0.68, 0.32]),
            })
    return pd.DataFrame(rows)


def make_partner_df(seed=42) -> pd.DataFrame:
    np.random.seed(seed)
    rows = []
    for partner, base_cost, base_rel in [("uber_direct", 7.10, 0.940), ("doordash_drive", 6.70, 0.935), ("own_fleet", 4.10, 0.980)]:
        for wh in WAREHOUSES:
            for week_offset in range(8):
                rows.append({
                    "week_start":           date.today() - timedelta(weeks=week_offset),
                    "partner":              partner,
                    "warehouse_id":         wh,
                    "avg_cost_per_delivery": round(base_cost + np.random.normal(0, 0.25), 2),
                    "reliability_rate":     round(np.clip(base_rel + np.random.normal(0, 0.015), 0.70, 1.0), 4),
                    "total_dispatched":     int(np.random.normal(800 if partner != "own_fleet" else 3_500, 200)),
                })
    return pd.DataFrame(rows)


# ---------------------------------------------------------------------------
# Plot 1: DCPO trend by warehouse (line chart)
# ---------------------------------------------------------------------------
def plot_dcpo_trend(df: pd.DataFrame):
    fig, ax = plt.subplots(figsize=(13, 5))
    for i, wh in enumerate(WAREHOUSES):
        sub = df[df["warehouse_id"] == wh].sort_values("date")
        ax.plot(sub["date"], sub["dcpo"], label=wh, color=COLORS[i], linewidth=1.8)

    ax.axhline(6.50, color="red", linestyle="--", linewidth=1.2, label="DCPO Target ($6.50)")
    ax.set_title("Delivery Cost Per Order (DCPO) — Last 60 Days", fontsize=14, fontweight="bold")
    ax.set_xlabel("Date")
    ax.set_ylabel("DCPO ($)")
    ax.yaxis.set_major_formatter(mticker.FormatStrFormatter("$%.2f"))
    ax.legend(loc="upper right", fontsize=9)
    plt.tight_layout()
    path = CHART_DIR / "01_dcpo_trend.png"
    fig.savefig(path, dpi=150)
    plt.close(fig)
    log.info("Saved %s", path)


# ---------------------------------------------------------------------------
# Plot 2: Defect rate trend (stacked area)
# ---------------------------------------------------------------------------
def plot_defect_trend(df: pd.DataFrame):
    agg = df.groupby("date")[["cancellation_rate", "dnr_rate"]].mean().reset_index()
    agg = agg.sort_values("date")

    fig, ax = plt.subplots(figsize=(13, 4))
    ax.stackplot(
        agg["date"],
        agg["cancellation_rate"] * 100,
        agg["dnr_rate"] * 100,
        labels=["Cancellation Rate", "DNR Rate"],
        colors=[COLORS[0], COLORS[1]],
        alpha=0.75,
    )
    ax.set_title("Defect Rates Over Time (Fleet Average)", fontsize=14, fontweight="bold")
    ax.set_xlabel("Date")
    ax.set_ylabel("Rate (%)")
    ax.yaxis.set_major_formatter(mticker.FormatStrFormatter("%.1f%%"))
    ax.legend(loc="upper left", fontsize=9)
    plt.tight_layout()
    path = CHART_DIR / "02_defect_trend.png"
    fig.savefig(path, dpi=150)
    plt.close(fig)
    log.info("Saved %s", path)


# ---------------------------------------------------------------------------
# Plot 3: 3PD vs own fleet — cost per delivery box plot
# ---------------------------------------------------------------------------
def plot_partner_cost_comparison(partner_df: pd.DataFrame):
    fig, axes = plt.subplots(1, 2, figsize=(13, 5))

    # Cost per delivery
    sns.boxplot(
        data=partner_df,
        x="partner",
        y="avg_cost_per_delivery",
        palette="Set2",
        ax=axes[0],
    )
    axes[0].set_title("Cost per Delivery by Partner", fontweight="bold")
    axes[0].set_ylabel("Avg Cost per Delivery ($)")
    axes[0].yaxis.set_major_formatter(mticker.FormatStrFormatter("$%.2f"))
    axes[0].set_xlabel("")

    # Reliability rate
    sns.boxplot(
        data=partner_df,
        x="partner",
        y="reliability_rate",
        palette="Set2",
        ax=axes[1],
    )
    axes[1].set_title("Reliability Rate by Partner", fontweight="bold")
    axes[1].set_ylabel("Reliability Rate")
    axes[1].yaxis.set_major_formatter(mticker.FormatStrFormatter("%.1%%"))
    axes[1].set_xlabel("")
    axes[1].axhline(0.93, color="red", linestyle="--", linewidth=1.2, label="Target (93%)")
    axes[1].legend()

    plt.suptitle("3PD Partner Performance vs Own Fleet", fontsize=13, fontweight="bold", y=1.01)
    plt.tight_layout()
    path = CHART_DIR / "03_partner_comparison.png"
    fig.savefig(path, dpi=150, bbox_inches="tight")
    plt.close(fig)
    log.info("Saved %s", path)


# ---------------------------------------------------------------------------
# Plot 4: Fee revenue vs DCPO scatter
# ---------------------------------------------------------------------------
def plot_fee_vs_dcpo(df: pd.DataFrame):
    fig, ax = plt.subplots(figsize=(9, 5))
    for i, wh in enumerate(WAREHOUSES):
        sub = df[df["warehouse_id"] == wh]
        ax.scatter(sub["fee_per_order"], sub["dcpo"], label=wh, alpha=0.5, color=COLORS[i], s=18)

    # Trend line
    x = df["fee_per_order"].values
    y = df["dcpo"].values
    m, b = np.polyfit(x, y, 1)
    ax.plot(sorted(x), [m * xi + b for xi in sorted(x)], color="black", linewidth=1.5, linestyle="--", label="Trend")

    ax.set_title("Fee Revenue per Order vs DCPO", fontsize=13, fontweight="bold")
    ax.set_xlabel("Fee Revenue per Order ($)")
    ax.set_ylabel("DCPO ($)")
    ax.legend(fontsize=8, loc="upper right")
    plt.tight_layout()
    path = CHART_DIR / "04_fee_vs_dcpo.png"
    fig.savefig(path, dpi=150)
    plt.close(fig)
    log.info("Saved %s", path)


# ---------------------------------------------------------------------------
# Plot 5: Sample size vs statistical power (A/B test design)
# ---------------------------------------------------------------------------
def plot_power_curve():
    from scipy import stats

    alpha    = 0.05
    baseline = 0.042   # baseline cancellation rate
    mdes     = [0.005, 0.010, 0.015, 0.020]
    ns       = np.arange(500, 25_000, 200)

    fig, ax = plt.subplots(figsize=(10, 5))

    for mde in mdes:
        powers = []
        p2 = baseline + mde
        for n in ns:
            p_pool = (baseline + p2) / 2
            se     = np.sqrt(p_pool * (1 - p_pool) * 2 / n)
            z_crit = stats.norm.ppf(1 - alpha / 2)
            effect = abs(p2 - baseline)
            power  = 1 - stats.norm.cdf(z_crit - effect / se) + stats.norm.cdf(-z_crit - effect / se)
            powers.append(power)
        ax.plot(ns, powers, label=f"MDE = {mde*100:.1f}pp")

    ax.axhline(0.80, color="red", linestyle="--", linewidth=1.2, label="80% Power target")
    ax.set_title("A/B Test Power Curve — Cancellation Rate Experiments", fontsize=13, fontweight="bold")
    ax.set_xlabel("Sample Size per Arm (orders)")
    ax.set_ylabel("Statistical Power")
    ax.yaxis.set_major_formatter(mticker.FormatStrFormatter("%.0%%"))
    ax.legend(fontsize=9)
    plt.tight_layout()
    path = CHART_DIR / "05_ab_power_curve.png"
    fig.savefig(path, dpi=150)
    plt.close(fig)
    log.info("Saved %s", path)


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
def main():
    log.info("Generating dispatch EDA charts → %s", CHART_DIR)
    dispatch_df  = make_dispatch_df()
    partner_df   = make_partner_df()

    plot_dcpo_trend(dispatch_df)
    plot_defect_trend(dispatch_df)
    plot_partner_cost_comparison(partner_df)
    plot_fee_vs_dcpo(dispatch_df)
    plot_power_curve()

    log.info("✅ All 5 charts saved to %s", CHART_DIR)


if __name__ == "__main__":
    main()
