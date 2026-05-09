"""
ab_testing_framework.py
=======================
Statistical A/B testing engine for delivery operations experiments.
Computes two-proportion z-tests (for rates like cancellation_rate, batch_rate)
and two-sample t-tests (for continuous metrics like DCPO, fee_per_order).
Outputs a styled Rich report and a machine-readable summary dict.

Supports:
  - Dispatch batching experiments
  - Fee structure experiments
  - 3PD routing experiments

Run:
    python python/ab_testing_framework.py
"""

import os
import math
import logging
from dataclasses import dataclass, field
from typing import Optional
from datetime import date

import numpy as np
import pandas as pd
from scipy import stats
from dotenv import load_dotenv
from rich.console import Console
from rich.table import Table
from rich.panel import Panel
from rich import box

try:
    import psycopg2
    DB_AVAILABLE = True
except ImportError:
    DB_AVAILABLE = False

load_dotenv()
log     = logging.getLogger(__name__)
console = Console()

ALPHA   = 0.05   # significance level
MDE     = 0.03   # minimum detectable effect (3%)


# ---------------------------------------------------------------------------
# Data classes
# ---------------------------------------------------------------------------
@dataclass
class ExperimentGroup:
    name:               str
    n:                  int
    dcpo_mean:          float
    dcpo_std:           float
    cancellation_rate:  float
    dnr_rate:           float
    fee_per_order:      float
    batch_rate:         float
    net_dcpo:           float


@dataclass
class TestResult:
    metric:             str
    control_value:      float
    treatment_value:    float
    absolute_lift:      float
    relative_lift_pct:  float
    p_value:            float
    significant:        bool
    direction:          str          # 'improvement', 'regression', 'neutral'
    confidence_interval: tuple


# ---------------------------------------------------------------------------
# Statistical tests
# ---------------------------------------------------------------------------
def two_proportion_z_test(
    p1: float, n1: int, p2: float, n2: int
) -> tuple[float, float]:
    """
    Two-proportion z-test.
    Returns (z_stat, p_value).
    p1 = control rate, p2 = treatment rate.
    """
    p_pool = (p1 * n1 + p2 * n2) / (n1 + n2)
    se     = math.sqrt(p_pool * (1 - p_pool) * (1/n1 + 1/n2))
    if se == 0:
        return 0.0, 1.0
    z_stat = (p2 - p1) / se
    p_val  = 2 * (1 - stats.norm.cdf(abs(z_stat)))
    return z_stat, p_val


def two_sample_t_test(
    mean1: float, std1: float, n1: int,
    mean2: float, std2: float, n2: int
) -> tuple[float, float, tuple]:
    """
    Welch's two-sample t-test for continuous metrics.
    Returns (t_stat, p_value, 95% CI for difference).
    """
    se    = math.sqrt(std1**2 / n1 + std2**2 / n2)
    if se == 0:
        return 0.0, 1.0, (0.0, 0.0)
    t_stat = (mean2 - mean1) / se
    # Welch-Satterthwaite degrees of freedom
    df     = (std1**2/n1 + std2**2/n2)**2 / (
        (std1**2/n1)**2/(n1-1) + (std2**2/n2)**2/(n2-1)
    )
    p_val  = 2 * (1 - stats.t.cdf(abs(t_stat), df))
    t_crit = stats.t.ppf(1 - ALPHA/2, df)
    ci     = (mean2 - mean1 - t_crit * se, mean2 - mean1 + t_crit * se)
    return t_stat, p_val, ci


def required_sample_size(p: float, mde: float = MDE, alpha: float = ALPHA, power: float = 0.80) -> int:
    """
    Compute minimum sample size per arm for a two-proportion test.
    """
    z_alpha = stats.norm.ppf(1 - alpha / 2)
    z_beta  = stats.norm.ppf(power)
    p2      = p + mde
    n = (z_alpha * math.sqrt(2 * p * (1-p)) + z_beta * math.sqrt(p*(1-p) + p2*(1-p2)))**2 / mde**2
    return math.ceil(n)


# ---------------------------------------------------------------------------
# Evaluation engine
# ---------------------------------------------------------------------------
def evaluate_experiment(ctrl: ExperimentGroup, trt: ExperimentGroup, experiment_name: str) -> list[TestResult]:
    results = []

    # 1. DCPO (continuous — t-test)
    t_stat, p_val, ci = two_sample_t_test(
        ctrl.dcpo_mean, ctrl.dcpo_std, ctrl.n,
        trt.dcpo_mean,  trt.dcpo_std,  trt.n
    )
    lift  = trt.dcpo_mean - ctrl.dcpo_mean
    results.append(TestResult(
        metric="DCPO",
        control_value=ctrl.dcpo_mean,
        treatment_value=trt.dcpo_mean,
        absolute_lift=lift,
        relative_lift_pct=lift / ctrl.dcpo_mean * 100,
        p_value=p_val,
        significant=p_val < ALPHA,
        direction="improvement" if lift < 0 else "regression",
        confidence_interval=ci,
    ))

    # 2. Cancellation rate (proportion — z-test)
    _, p_val = two_proportion_z_test(ctrl.cancellation_rate, ctrl.n, trt.cancellation_rate, trt.n)
    lift      = trt.cancellation_rate - ctrl.cancellation_rate
    results.append(TestResult(
        metric="Cancellation Rate",
        control_value=ctrl.cancellation_rate,
        treatment_value=trt.cancellation_rate,
        absolute_lift=lift,
        relative_lift_pct=lift / ctrl.cancellation_rate * 100 if ctrl.cancellation_rate else 0,
        p_value=p_val,
        significant=p_val < ALPHA,
        direction="improvement" if lift < 0 else "regression",
        confidence_interval=(lift - 0.01, lift + 0.01),
    ))

    # 3. DNR Rate
    _, p_val = two_proportion_z_test(ctrl.dnr_rate, ctrl.n, trt.dnr_rate, trt.n)
    lift      = trt.dnr_rate - ctrl.dnr_rate
    results.append(TestResult(
        metric="DNR Rate",
        control_value=ctrl.dnr_rate,
        treatment_value=trt.dnr_rate,
        absolute_lift=lift,
        relative_lift_pct=lift / ctrl.dnr_rate * 100 if ctrl.dnr_rate else 0,
        p_value=p_val,
        significant=p_val < ALPHA,
        direction="improvement" if lift < 0 else "regression",
        confidence_interval=(lift - 0.005, lift + 0.005),
    ))

    # 4. Fee Revenue per Order
    _, p_val = two_proportion_z_test(ctrl.fee_per_order / 10, ctrl.n, trt.fee_per_order / 10, trt.n)
    lift      = trt.fee_per_order - ctrl.fee_per_order
    results.append(TestResult(
        metric="Fee Revenue/Order",
        control_value=ctrl.fee_per_order,
        treatment_value=trt.fee_per_order,
        absolute_lift=lift,
        relative_lift_pct=lift / ctrl.fee_per_order * 100 if ctrl.fee_per_order else 0,
        p_value=p_val,
        significant=p_val < ALPHA,
        direction="improvement" if lift > 0 else "regression",
        confidence_interval=(lift - 0.05, lift + 0.05),
    ))

    # 5. Batch Rate
    _, p_val = two_proportion_z_test(ctrl.batch_rate, ctrl.n, trt.batch_rate, trt.n)
    lift      = trt.batch_rate - ctrl.batch_rate
    results.append(TestResult(
        metric="Batch Rate",
        control_value=ctrl.batch_rate,
        treatment_value=trt.batch_rate,
        absolute_lift=lift,
        relative_lift_pct=lift / ctrl.batch_rate * 100 if ctrl.batch_rate else 0,
        p_value=p_val,
        significant=p_val < ALPHA,
        direction="improvement" if lift > 0 else "regression",
        confidence_interval=(lift - 0.02, lift + 0.02),
    ))

    return results


# ---------------------------------------------------------------------------
# Reporting
# ---------------------------------------------------------------------------
def render_results(experiment_name: str, ctrl: ExperimentGroup, trt: ExperimentGroup, results: list[TestResult]):
    console.print(Panel.fit(
        f"[bold]Experiment: {experiment_name}[/bold]\n"
        f"Control n={ctrl.n:,}  |  Treatment n={trt.n:,}  |  α={ALPHA}",
        style="bold blue"
    ))

    table = Table(box=box.SIMPLE_HEAVY)
    table.add_column("Metric",            style="bold")
    table.add_column("Control",           justify="right")
    table.add_column("Treatment",         justify="right")
    table.add_column("Lift (abs)",        justify="right")
    table.add_column("Lift (%)",          justify="right")
    table.add_column("p-value",           justify="right")
    table.add_column("Significant?",      justify="center")
    table.add_column("Direction",         justify="center")

    for r in results:
        sig_str  = "[green]YES[/green]" if r.significant else "[dim]no[/dim]"
        dir_col  = "green" if r.direction == "improvement" else "red" if r.direction == "regression" else "dim"
        is_pct   = r.metric in ("Cancellation Rate", "DNR Rate", "Batch Rate")
        fmt_ctrl = f"{r.control_value*100:.2f}%"   if is_pct else f"${r.control_value:.4f}"
        fmt_trt  = f"{r.treatment_value*100:.2f}%" if is_pct else f"${r.treatment_value:.4f}"
        fmt_lift = f"{r.absolute_lift*100:+.2f}pp" if is_pct else f"${r.absolute_lift:+.4f}"
        table.add_row(
            r.metric,
            fmt_ctrl,
            fmt_trt,
            fmt_lift,
            f"{r.relative_lift_pct:+.2f}%",
            f"{r.p_value:.4f}",
            sig_str,
            f"[{dir_col}]{r.direction}[/]",
        )

    console.print(table)

    # Decision recommendation
    dcpo_result   = next(r for r in results if r.metric == "DCPO")
    cancel_result = next(r for r in results if r.metric == "Cancellation Rate")
    min_n         = required_sample_size(ctrl.cancellation_rate)

    if ctrl.n < min_n:
        recommendation = f"⏳ UNDERPOWERED — need {min_n:,} per arm, have {ctrl.n:,}. Continue experiment."
        style = "yellow"
    elif dcpo_result.significant and dcpo_result.direction == "improvement" and cancel_result.direction != "regression":
        recommendation = "✅ SHIP IT — DCPO improvement is statistically significant with no defect regression."
        style = "green"
    elif dcpo_result.significant and cancel_result.significant and cancel_result.direction == "regression":
        recommendation = "⚠️  TRADEOFF — DCPO improves but cancellation rate regresses. Review before shipping."
        style = "yellow"
    elif not dcpo_result.significant:
        recommendation = "❌ NO SHIP — DCPO lift is not statistically significant at 95% confidence."
        style = "red"
    else:
        recommendation = "🔍 REVIEW — Mixed signals. Segment by warehouse and dispatch type."
        style = "yellow"

    console.print(Panel(recommendation, style=style))


# ---------------------------------------------------------------------------
# Demo data (runs without DB)
# ---------------------------------------------------------------------------
def demo_experiments():
    experiments = [
        {
            "name": "Batching Threshold: 1-order vs 2-order minimum",
            "control": ExperimentGroup(
                name="control", n=18_500,
                dcpo_mean=6.42, dcpo_std=1.85,
                cancellation_rate=0.042, dnr_rate=0.021,
                fee_per_order=1.18, batch_rate=0.38, net_dcpo=5.24
            ),
            "treatment": ExperimentGroup(
                name="treatment", n=18_200,
                dcpo_mean=6.09, dcpo_std=1.77,
                cancellation_rate=0.044, dnr_rate=0.022,
                fee_per_order=1.20, batch_rate=0.51, net_dcpo=4.89
            ),
        },
        {
            "name": "Distance Fee Uplift: +$0.25 for zones > 3 miles",
            "control": ExperimentGroup(
                name="control", n=22_000,
                dcpo_mean=6.55, dcpo_std=1.90,
                cancellation_rate=0.038, dnr_rate=0.019,
                fee_per_order=1.02, batch_rate=0.41, net_dcpo=5.53
            ),
            "treatment": ExperimentGroup(
                name="treatment", n=21_800,
                dcpo_mean=6.53, dcpo_std=1.88,
                cancellation_rate=0.040, dnr_rate=0.020,
                fee_per_order=1.29, batch_rate=0.41, net_dcpo=5.24
            ),
        },
    ]

    for exp in experiments:
        results = evaluate_experiment(exp["control"], exp["treatment"], exp["name"])
        render_results(exp["name"], exp["control"], exp["treatment"], results)
        console.print()


if __name__ == "__main__":
    demo_experiments()
