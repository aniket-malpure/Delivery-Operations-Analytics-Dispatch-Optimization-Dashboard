"""
claude_insights.py
==================
Leverages the Claude API to synthesize delivery operations KPI data
into stakeholder-ready insight reports and actionable recommendations.

Capabilities:
  - Anomaly narrative generation (DCPO spikes, defect surges, partner drops)
  - Experiment result interpretation
  - Weekly operations digest for leadership
  - Natural language querying of KPI summaries

Run:
    python python/claude_insights.py

Set ANTHROPIC_API_KEY in .env before running.
"""

import os
import json
import logging
from datetime import date, timedelta
from typing import Optional

import anthropic
from dotenv import load_dotenv
from rich.console import Console
from rich.panel import Panel
from rich.markdown import Markdown

load_dotenv()
log     = logging.getLogger(__name__)
console = Console()

MODEL   = "claude-opus-4-20250514"


# ---------------------------------------------------------------------------
# Sample KPI payload (in production this comes from the DB / tracker)
# ---------------------------------------------------------------------------
SAMPLE_KPI_PAYLOAD = {
    "report_date": str(date.today()),
    "lookback_days": 7,
    "warehouses": ["WH_ATL", "WH_MIA", "WH_PHL", "WH_NYC", "WH_CHI"],
    "fleet_summary": {
        "total_orders": 87_420,
        "completed_orders": 82_190,
        "cancellation_rate": 0.0412,
        "dnr_rate": 0.0189,
        "defect_rate": 0.0601,
        "dcpo": 6.38,
        "net_dcpo": 4.91,
        "batch_rate": 0.432,
        "fee_revenue_total": 98_320.50,
        "fee_per_order": 1.20,
    },
    "anomalies": [
        {
            "type": "DCPO_SPIKE",
            "warehouse": "WH_PHL",
            "value": 7.84,
            "baseline": 6.38,
            "pct_above_baseline": 0.228,
            "date": str(date.today() - timedelta(days=1)),
        },
        {
            "type": "DEFECT_RATE_ANOMALY",
            "warehouse": "WH_ATL",
            "dispatch_type": "3pd",
            "defect_rate": 0.097,
            "baseline_defect_rate": 0.058,
            "defect_cost": 4_180.00,
            "date": str(date.today() - timedelta(days=2)),
        },
        {
            "type": "PARTNER_RELIABILITY_DROP",
            "partner": "uber_direct",
            "warehouse": "WH_NYC",
            "daily_reliability": 0.876,
            "baseline_reliability": 0.938,
            "reliability_delta": -0.062,
            "date": str(date.today()),
        },
    ],
    "active_experiments": [
        {
            "name": "Batching Threshold: 1-order vs 2-order minimum",
            "domain": "dispatch",
            "days_running": 30,
            "control_n": 18_500,
            "treatment_n": 18_200,
            "primary_metric": "dcpo",
            "dcpo_lift_pct": -5.14,
            "cancel_rate_lift_pp": 0.20,
            "statistical_significance": True,
            "recommendation": "SHIP IT",
        },
        {
            "name": "Distance Fee Uplift: +$0.25 for zones > 3 miles",
            "domain": "fee",
            "days_running": 45,
            "control_n": 22_000,
            "treatment_n": 21_800,
            "primary_metric": "fee_revenue_per_order",
            "fee_lift_abs": 0.27,
            "repurchase_rate_delta_pp": -0.80,
            "statistical_significance": True,
            "recommendation": "SHIP IT — acceptable repurchase rate tradeoff",
        },
    ],
    "partner_cost_30d": {
        "uber_direct":   {"total_cost": 42_800, "orders": 6_100, "cost_per_delivery": 7.02},
        "doordash_drive":{"total_cost": 38_200, "orders": 5_700, "cost_per_delivery": 6.70},
        "own_fleet":     {"total_cost": 310_000, "orders": 75_620, "cost_per_delivery": 4.10},
    },
}


# ---------------------------------------------------------------------------
# Prompts
# ---------------------------------------------------------------------------
ANOMALY_PROMPT = """
You are a senior data analyst at a rapid-delivery company. Your job is to synthesize
operational KPI data into crisp, actionable insights for a cross-functional leadership
audience that includes Product, Engineering, Operations, and Customer Service.

You have been given a JSON payload containing:
- Fleet-level KPI summary for the past 7 days
- A list of detected anomalies (DCPO spikes, defect rate surges, partner reliability drops)
- Active A/B experiment statuses
- 3PD partner cost benchmarks

Your output should be a **Weekly Ops Digest** structured as follows:
1. **Executive Summary** (3-4 sentences max — what is most important this week)
2. **DCPO & Dispatch Health** (key findings, root causes if identifiable)
3. **Delivery Quality Alerts** (defect rate anomalies, cancellations, DNRs)
4. **3PD Partner Performance** (cost per delivery vs own fleet, reliability alerts)
5. **Fee Revenue Update** (fee attach rates, revenue vs DCPO offset)
6. **Experiment Readouts** (decisions and next steps for active experiments)
7. **Recommended Actions** (numbered, owner-assignable, specific)

Tone: Direct, data-driven, concise. No filler phrases. Flag urgency clearly.
Format: Markdown with bold headers.
"""

NL_QUERY_PROMPT = """
You are a data assistant for a delivery operations team. You have access to the following
KPI summary data (JSON). Answer the user's question in 2-4 sentences with specific numbers
from the data. If the data does not support a precise answer, say so clearly.

KPI Data:
{kpi_json}

Question: {question}
"""


# ---------------------------------------------------------------------------
# Claude API wrappers
# ---------------------------------------------------------------------------
def generate_weekly_digest(kpi_payload: dict) -> str:
    """
    Calls Claude to generate a structured weekly operations digest
    from the KPI payload.
    """
    client = anthropic.Anthropic(api_key=os.getenv("ANTHROPIC_API_KEY"))

    kpi_json = json.dumps(kpi_payload, indent=2)

    message = client.messages.create(
        model=MODEL,
        max_tokens=1800,
        system=ANOMALY_PROMPT,
        messages=[
            {
                "role": "user",
                "content": f"Here is the KPI data for the week ending {kpi_payload['report_date']}:\n\n```json\n{kpi_json}\n```\n\nGenerate the Weekly Ops Digest.",
            }
        ],
    )

    return message.content[0].text


def answer_nl_question(kpi_payload: dict, question: str) -> str:
    """
    Answers a natural language question about the KPI data.
    """
    client = anthropic.Anthropic(api_key=os.getenv("ANTHROPIC_API_KEY"))

    prompt = NL_QUERY_PROMPT.format(
        kpi_json=json.dumps(kpi_payload, indent=2),
        question=question,
    )

    message = client.messages.create(
        model=MODEL,
        max_tokens=400,
        messages=[{"role": "user", "content": prompt}],
    )

    return message.content[0].text


def generate_anomaly_narrative(anomaly: dict) -> str:
    """
    Generates a 2-3 sentence plain-English narrative for a single anomaly.
    Used to auto-populate Slack alert messages or Looker annotation comments.
    """
    client = anthropic.Anthropic(api_key=os.getenv("ANTHROPIC_API_KEY"))

    message = client.messages.create(
        model=MODEL,
        max_tokens=200,
        messages=[
            {
                "role": "user",
                "content": (
                    "Write a 2-3 sentence plain-English operational alert for the following anomaly. "
                    "Be specific. Name the warehouse, metric, and magnitude. Suggest one likely root cause "
                    "and one immediate action.\n\n"
                    f"Anomaly data: {json.dumps(anomaly, indent=2)}"
                ),
            }
        ],
    )

    return message.content[0].text


# ---------------------------------------------------------------------------
# Main demo runner
# ---------------------------------------------------------------------------
def run_demo():
    api_key = os.getenv("ANTHROPIC_API_KEY")

    if not api_key:
        console.print("[yellow]⚠️  ANTHROPIC_API_KEY not set. Showing prompt templates only.[/yellow]\n")
        console.print(Panel(ANOMALY_PROMPT, title="System Prompt: Weekly Ops Digest", expand=False))
        console.print("\n[bold]Sample KPI Payload that would be sent:[/bold]")
        console.print(json.dumps(SAMPLE_KPI_PAYLOAD, indent=2))
        return

    console.print(Panel.fit("[bold blue]Claude Delivery Ops Insight Engine[/bold blue]"))

    # 1. Weekly digest
    console.print("\n[bold]Generating Weekly Ops Digest...[/bold]")
    digest = generate_weekly_digest(SAMPLE_KPI_PAYLOAD)
    console.print(Markdown(digest))

    # 2. Anomaly narratives
    console.print("\n[bold]Generating Anomaly Narratives for Slack Alerts...[/bold]")
    for anomaly in SAMPLE_KPI_PAYLOAD["anomalies"]:
        narrative = generate_anomaly_narrative(anomaly)
        console.print(Panel(
            narrative,
            title=f"🚨 {anomaly['type']} — {anomaly.get('warehouse', anomaly.get('partner', '?'))}",
            style="red"
        ))

    # 3. NL query demo
    questions = [
        "Which warehouse had the worst DCPO this week and by how much?",
        "What is the net DCPO after fee offsets this week?",
        "Should we ship the batching experiment based on current results?",
    ]
    console.print("\n[bold]Natural Language Query Demo:[/bold]")
    for q in questions:
        console.print(f"\n[cyan]Q: {q}[/cyan]")
        answer = answer_nl_question(SAMPLE_KPI_PAYLOAD, q)
        console.print(f"[white]{answer}[/white]")


if __name__ == "__main__":
    run_demo()
