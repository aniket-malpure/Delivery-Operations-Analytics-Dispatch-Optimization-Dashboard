# Delivery Operations Analytics & Dispatch Optimization Dashboard

A production-grade analytics framework for monitoring **dispatch efficiency**, **delivery cost per order (DCPO)**, **third-party delivery (3PD) partner reliability**, **delivery defect rates**, and **fee revenue optimization** — with an integrated **Claude AI** layer for automated operational insights and a **Looker** dashboard layer for stakeholder reporting.

---

## Project Overview

| Domain | Coverage |
|---|---|
| Dispatch Analytics | Batching efficiency, DCPO, order routing KPIs |
| 3PD Partner Monitoring | Uber Direct, DoorDash Drive cost & reliability |
| Delivery Defect Tracking | Cancellations, DNRs, failure root causes |
| Fee Revenue Optimization | Distance-based fees, priority fees, A/B experiments |
| AI-Powered Insights | Claude API synthesizing anomalies into recommendations |
| Looker Dashboards | LookML models, explores, and dashboard definitions |

---

## Architecture

```
Raw Operational Data (PostgreSQL / Redshift)
        │
        ▼
  SQL Analytics Layer (sql/)
  ├── Schema & staging tables
  ├── Dispatch KPI views
  ├── 3PD reliability aggregates
  ├── Defect tracking models
  ├── Fee revenue rollups
  └── A/B experiment result queries
        │
        ▼
  Python Processing Layer (python/)
  ├── Synthetic data generator (for demo/testing)
  ├── KPI tracker & anomaly detector
  ├── A/B testing framework (statistical significance)
  ├── Claude AI insight synthesizer
  └── Dashboard data exporter (Looker-ready JSON)
        │
        ▼
  Looker Reporting Layer (looker/)
  ├── LookML model & explores
  └── Dashboard definitions
        │
        ▼
  Stakeholder Dashboards & Automated Insight Reports
```

---

## Setup

### 1. Install Python dependencies

```bash
pip install -r requirements.txt
```

### 2. Configure environment variables

```bash
cp .env.example .env
# Edit .env with your DB credentials and Anthropic API key
```

### 3. Initialize the database schema

```bash
psql -U your_user -d your_db -f sql/01_schema.sql
```

### 4. Generate synthetic data (for local demo)

```bash
python python/data_generator.py
```

### 5. Run KPI tracker

```bash
python python/dispatch_kpi_tracker.py
```

### 6. Run A/B experiment analysis

```bash
python python/ab_testing_framework.py
```

### 7. Generate Claude AI insights report

```bash
python python/claude_insights.py
```

### 8. Export data for Looker

```bash
python python/dashboard_exporter.py
```

---

## Key Metrics Tracked

- **DCPO** — Delivery Cost Per Order (primary financial KPI)
- **Batch Rate** — % of orders fulfilled in multi-order batches
- **3PD Utilization Rate** — Share of orders dispatched to 3PD vs own fleet
- **3PD Cost per Delivery** — Tracked by partner (Uber Direct, DoorDash Drive)
- **Cancellation Rate** — % orders cancelled before delivery
- **DNR Rate** — Did-Not-Receive reports as % of completed deliveries
- **Fee Revenue per Order** — Priority + distance fees collected
- **Defect Cost** — Financial cost of cancellations + DNRs

---

## A/B Experiments Supported

- Dispatch batching threshold changes (1-order vs 2-order batch minimum)
- 3PD routing priority rules (own fleet first vs cost-optimized)
- Fee structure variations (flat vs distance-tiered)
- Priority fee incentive experiments

---

## Project Structure

```
delivery-ops-analytics/
├── README.md
├── requirements.txt
├── .env.example
├── sql/
│   ├── 01_schema.sql               # Table definitions
│   ├── 02_dispatch_analytics.sql   # Batching efficiency & DCPO views
│   ├── 03_3pd_reliability.sql      # Third-party partner KPIs
│   ├── 04_defect_tracking.sql      # Cancellations, DNRs, root causes
│   ├── 05_fee_revenue.sql          # Fee strategy & revenue analysis
│   └── 06_ab_experiment_results.sql # Experiment result queries
├── python/
│   ├── data_generator.py           # Synthetic data for demo
│   ├── dispatch_kpi_tracker.py     # KPI monitoring & anomaly detection
│   ├── ab_testing_framework.py     # Statistical A/B testing engine
│   ├── claude_insights.py          # Claude AI insight synthesizer
│   └── dashboard_exporter.py       # Looker-ready data export
├── looker/
│   ├── delivery_ops.model.lkml     # LookML model definition
│   ├── dispatch.explore.lkml       # Explores for dispatch & defects
│   └── delivery_kpis.dashboard.lookml  # Dashboard definition
└── notebooks/
    └── dispatch_eda.py             # Exploratory analysis script
```
