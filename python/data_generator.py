"""
data_generator.py
=================
Generates realistic synthetic delivery operations data and loads it into
the PostgreSQL database defined in 01_schema.sql.

Run:
    python python/data_generator.py
"""

import os
import uuid
import random
import logging
from datetime import datetime, timedelta, date

import numpy as np
import pandas as pd
from faker import Faker
from dotenv import load_dotenv
import psycopg2
from psycopg2.extras import execute_values

load_dotenv()
logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger(__name__)

fake = Faker()
random.seed(42)
np.random.seed(42)

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------
WAREHOUSES    = ["WH_ATL", "WH_MIA", "WH_PHL", "WH_NYC", "WH_CHI"]
ZONES         = [f"ZONE_{i:02d}" for i in range(1, 21)]
PARTNERS      = ["uber_direct", "doordash_drive"]
CANCEL_REASONS = [
    "customer_requested", "out_of_stock", "driver_unavailable",
    "weather", "address_issue", "payment_failed"
]
DNR_REASONS   = [
    "wrong_address", "not_home", "access_denied",
    "stolen_from_doorstep", "driver_error"
]
N_ORDERS      = 120_000   # total synthetic orders
N_DAYS        = 90        # lookback window
EXPERIMENT_IDS = [str(uuid.uuid4()) for _ in range(4)]

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
def get_conn():
    return psycopg2.connect(
        host=os.getenv("DB_HOST", "localhost"),
        port=int(os.getenv("DB_PORT", 5432)),
        dbname=os.getenv("DB_NAME", "delivery_ops"),
        user=os.getenv("DB_USER", "postgres"),
        password=os.getenv("DB_PASSWORD", ""),
    )


def random_datetime(days_back: int = N_DAYS) -> datetime:
    start = datetime.utcnow() - timedelta(days=days_back)
    return start + timedelta(seconds=random.randint(0, days_back * 86400))


# ---------------------------------------------------------------------------
# Experiment Registry
# ---------------------------------------------------------------------------
EXPERIMENTS = [
    {
        "experiment_id":   EXPERIMENT_IDS[0],
        "experiment_name": "Batching Threshold: 1-order vs 2-order minimum",
        "description":     "Tests whether requiring a minimum batch of 2 orders improves DCPO without increasing cancellation rate",
        "domain":          "dispatch",
        "start_date":      date.today() - timedelta(days=30),
        "end_date":        None,
        "status":          "running",
        "control_config":  '{"min_batch_size": 1}',
        "treatment_config":'{"min_batch_size": 2}',
        "primary_metric":  "dcpo",
        "success_threshold": 0.03,
        "created_by":      "aniket.malpure@gopuff.com",
    },
    {
        "experiment_id":   EXPERIMENT_IDS[1],
        "experiment_name": "Distance Fee Uplift: +$0.25 for zones > 3 miles",
        "description":     "Tests incremental fee revenue from distance uplift while monitoring repurchase rates",
        "domain":          "fee",
        "start_date":      date.today() - timedelta(days=45),
        "end_date":        date.today() - timedelta(days=15),
        "status":          "completed",
        "control_config":  '{"distance_fee_rate": 0.50}',
        "treatment_config":'{"distance_fee_rate": 0.75}',
        "primary_metric":  "fee_revenue_per_order",
        "success_threshold": 0.05,
        "created_by":      "aniket.malpure@gopuff.com",
    },
    {
        "experiment_id":   EXPERIMENT_IDS[2],
        "experiment_name": "3PD Routing: Cost-optimized vs Own-fleet First",
        "description":     "Tests dispatching to 3PD when cost savings exceed $1.50 per order vs defaulting to own fleet",
        "domain":          "dispatch",
        "start_date":      date.today() - timedelta(days=20),
        "end_date":        None,
        "status":          "running",
        "control_config":  '{"routing": "own_fleet_first"}',
        "treatment_config":'{"routing": "cost_optimized", "3pd_threshold": 1.50}',
        "primary_metric":  "net_dcpo",
        "success_threshold": 0.05,
        "created_by":      "aniket.malpure@gopuff.com",
    },
    {
        "experiment_id":   EXPERIMENT_IDS[3],
        "experiment_name": "Priority Fee: $0.99 flat vs no priority fee",
        "description":     "Tests attaching a $0.99 priority fee to all express orders",
        "domain":          "fee",
        "start_date":      date.today() - timedelta(days=60),
        "end_date":        date.today() - timedelta(days=30),
        "status":          "completed",
        "control_config":  '{"priority_fee": 0}',
        "treatment_config":'{"priority_fee": 0.99}',
        "primary_metric":  "fee_revenue_per_order",
        "success_threshold": 0.10,
        "created_by":      "aniket.malpure@gopuff.com",
    },
]


# ---------------------------------------------------------------------------
# Order Generator
# ---------------------------------------------------------------------------
def generate_orders(n: int) -> pd.DataFrame:
    log.info("Generating %d synthetic orders...", n)
    records = []

    for _ in range(n):
        created_at  = random_datetime()
        warehouse   = random.choice(WAREHOUSES)
        zone        = random.choice(ZONES)
        distance    = round(max(0.3, np.random.exponential(2.5)), 2)
        dispatch    = "3pd" if random.random() < 0.35 else "own_fleet"
        partner     = random.choice(PARTNERS) if dispatch == "3pd" else None

        # Assign experiment group (20% of orders in any experiment)
        exp_id, exp_group = None, None
        if random.random() < 0.20:
            exp_id    = random.choice(EXPERIMENT_IDS)
            exp_group = "control" if random.random() < 0.50 else "treatment"

        # Cost model
        base_cost   = round(3.50 + distance * 0.90 + random.uniform(-0.50, 0.80), 2)
        if dispatch == "3pd":
            base_cost = round(base_cost * random.uniform(0.85, 1.15), 2)

        # Fee model
        priority_fee  = round(random.uniform(0.5, 1.5), 2) if random.random() < 0.30 else 0.0
        distance_fee  = round(max(0, distance - 1.0) * 0.50, 2) if distance > 1.0 else 0.0
        total_fee     = round(priority_fee + distance_fee, 2)

        # Batch assignment (~40% of own_fleet orders batched)
        batch_id, batch_pos = None, None
        if dispatch == "own_fleet" and random.random() < 0.40:
            batch_id  = str(uuid.uuid4())
            batch_pos = random.randint(1, 3)

        # Order outcome
        rand = random.random()
        if rand < 0.04:
            status = "cancelled"
            cancel_reason = random.choice(CANCEL_REASONS)
            dnr_reason    = None
        elif rand < 0.06:
            status        = "dnr"
            cancel_reason = None
            dnr_reason    = random.choice(DNR_REASONS)
        else:
            status        = "completed"
            cancel_reason = None
            dnr_reason    = None

        fulfilled_at = (
            created_at + timedelta(minutes=random.randint(18, 55))
            if status == "completed" else None
        )

        records.append({
            "order_id":          str(uuid.uuid4()),
            "created_at":        created_at,
            "fulfilled_at":      fulfilled_at,
            "warehouse_id":      warehouse,
            "customer_id":       str(uuid.uuid4()),
            "order_status":      status,
            "dispatch_type":     dispatch,
            "partner_id":        partner,
            "batch_id":          batch_id,
            "batch_position":    batch_pos,
            "delivery_zone_id":  zone,
            "distance_miles":    distance,
            "base_delivery_cost": base_cost,
            "priority_fee":      priority_fee,
            "distance_fee":      distance_fee,
            "total_fee_collected": total_fee,
            "experiment_group":  exp_group,
            "experiment_id":     exp_id,
            "cancellation_reason": cancel_reason,
            "dnr_reason":        dnr_reason,
        })

    return pd.DataFrame(records)


def generate_defects(orders_df: pd.DataFrame) -> pd.DataFrame:
    """Generate defect records for all cancelled / DNR orders."""
    defect_orders = orders_df[orders_df["order_status"].isin(["cancelled", "dnr"])]
    records = []
    for _, row in defect_orders.iterrows():
        defect_type = "cancellation" if row["order_status"] == "cancelled" else "dnr"
        records.append({
            "order_id":    row["order_id"],
            "defect_type": defect_type,
            "reported_at": row["created_at"] + timedelta(hours=random.randint(1, 6)),
            "root_cause":  row["cancellation_reason"] or row["dnr_reason"],
            "defect_cost": round(random.uniform(4.50, 12.00), 2),
            "resolved":    random.random() < 0.70,
        })
    return pd.DataFrame(records)


# ---------------------------------------------------------------------------
# Load Functions
# ---------------------------------------------------------------------------
def load_experiments(conn):
    log.info("Loading %d experiments...", len(EXPERIMENTS))
    with conn.cursor() as cur:
        execute_values(
            cur,
            """
            INSERT INTO experiments (
                experiment_id, experiment_name, description, domain,
                start_date, end_date, status, control_config,
                treatment_config, primary_metric, success_threshold, created_by
            ) VALUES %s
            ON CONFLICT (experiment_id) DO NOTHING
            """,
            [
                (
                    e["experiment_id"], e["experiment_name"], e["description"],
                    e["domain"], e["start_date"], e["end_date"], e["status"],
                    e["control_config"], e["treatment_config"],
                    e["primary_metric"], e["success_threshold"], e["created_by"],
                )
                for e in EXPERIMENTS
            ],
        )
    conn.commit()
    log.info("Experiments loaded.")


def load_orders(conn, df: pd.DataFrame):
    log.info("Loading %d orders...", len(df))
    cols = [
        "order_id", "created_at", "fulfilled_at", "warehouse_id", "customer_id",
        "order_status", "dispatch_type", "partner_id", "batch_id", "batch_position",
        "delivery_zone_id", "distance_miles", "base_delivery_cost", "priority_fee",
        "distance_fee", "total_fee_collected", "experiment_group", "experiment_id",
        "cancellation_reason", "dnr_reason",
    ]
    rows = [tuple(r) for r in df[cols].itertuples(index=False)]
    with conn.cursor() as cur:
        execute_values(
            cur,
            f"""
            INSERT INTO orders ({', '.join(cols)}) VALUES %s
            ON CONFLICT (order_id) DO NOTHING
            """,
            rows,
            page_size=5000,
        )
    conn.commit()
    log.info("Orders loaded.")


def load_defects(conn, df: pd.DataFrame):
    log.info("Loading %d defects...", len(df))
    cols = ["order_id", "defect_type", "reported_at", "root_cause", "defect_cost", "resolved"]
    rows = [tuple(r) for r in df[cols].itertuples(index=False)]
    with conn.cursor() as cur:
        execute_values(
            cur,
            f"INSERT INTO delivery_defects ({', '.join(cols)}) VALUES %s",
            rows,
            page_size=2000,
        )
    conn.commit()
    log.info("Defects loaded.")


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
def main():
    conn = get_conn()
    try:
        load_experiments(conn)
        orders_df  = generate_orders(N_ORDERS)
        defects_df = generate_defects(orders_df)
        load_orders(conn, orders_df)
        load_defects(conn, defects_df)
        log.info("✅ Data generation complete. %d orders, %d defects.", len(orders_df), len(defects_df))
    finally:
        conn.close()


if __name__ == "__main__":
    main()
