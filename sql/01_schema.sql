-- =============================================================================
-- 01_schema.sql
-- Delivery Operations Analytics — Table Definitions
-- =============================================================================

-- -----------------------------------------------------------------------------
-- ORDERS — Core order fact table
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS orders (
    order_id            VARCHAR(36)     PRIMARY KEY,
    created_at          TIMESTAMP       NOT NULL,
    fulfilled_at        TIMESTAMP,
    warehouse_id        VARCHAR(20)     NOT NULL,
    customer_id         VARCHAR(36)     NOT NULL,
    order_status        VARCHAR(30)     NOT NULL,  -- 'completed', 'cancelled', 'dnr'
    dispatch_type       VARCHAR(20)     NOT NULL,  -- 'own_fleet', '3pd'
    partner_id          VARCHAR(30),               -- 'uber_direct', 'doordash_drive', NULL
    batch_id            VARCHAR(36),               -- NULL if not batched
    batch_position      INT,                       -- position within batch
    delivery_zone_id    VARCHAR(20)     NOT NULL,
    distance_miles      NUMERIC(6,2)    NOT NULL,
    base_delivery_cost  NUMERIC(8,2)    NOT NULL,
    priority_fee        NUMERIC(6,2)    DEFAULT 0,
    distance_fee        NUMERIC(6,2)    DEFAULT 0,
    total_fee_collected NUMERIC(8,2)    DEFAULT 0,
    experiment_group    VARCHAR(20),               -- 'control', 'treatment', NULL
    experiment_id       VARCHAR(36),
    cancellation_reason VARCHAR(100),
    dnr_reason          VARCHAR(100)
);

-- -----------------------------------------------------------------------------
-- BATCHES — Dispatch batch metadata
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS batches (
    batch_id            VARCHAR(36)     PRIMARY KEY,
    created_at          TIMESTAMP       NOT NULL,
    warehouse_id        VARCHAR(20)     NOT NULL,
    dispatch_type       VARCHAR(20)     NOT NULL,
    partner_id          VARCHAR(30),
    order_count         INT             NOT NULL,
    total_distance_miles NUMERIC(8,2),
    batch_cost          NUMERIC(10,2),
    completed_at        TIMESTAMP,
    batch_status        VARCHAR(20)     NOT NULL   -- 'completed', 'partial', 'failed'
);

-- -----------------------------------------------------------------------------
-- 3PD PARTNER COSTS — Daily cost ledger per partner
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS partner_cost_ledger (
    ledger_id           SERIAL          PRIMARY KEY,
    report_date         DATE            NOT NULL,
    partner_id          VARCHAR(30)     NOT NULL,  -- 'uber_direct', 'doordash_drive'
    warehouse_id        VARCHAR(20)     NOT NULL,
    orders_dispatched   INT             NOT NULL,
    orders_completed    INT             NOT NULL,
    orders_failed       INT             DEFAULT 0,
    total_cost          NUMERIC(12,2)   NOT NULL,
    cost_per_delivery   NUMERIC(8,2)    NOT NULL,
    avg_delivery_minutes NUMERIC(6,2),
    UNIQUE (report_date, partner_id, warehouse_id)
);

-- -----------------------------------------------------------------------------
-- DEFECTS — Delivery failure event log
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS delivery_defects (
    defect_id           SERIAL          PRIMARY KEY,
    order_id            VARCHAR(36)     NOT NULL REFERENCES orders(order_id),
    defect_type         VARCHAR(30)     NOT NULL,  -- 'cancellation', 'dnr', 'late', 'damaged'
    reported_at         TIMESTAMP       NOT NULL,
    root_cause          VARCHAR(100),
    defect_cost         NUMERIC(8,2)    NOT NULL,
    resolved            BOOLEAN         DEFAULT FALSE,
    resolution_notes    TEXT
);

-- -----------------------------------------------------------------------------
-- EXPERIMENTS — A/B test configuration registry
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS experiments (
    experiment_id       VARCHAR(36)     PRIMARY KEY,
    experiment_name     VARCHAR(100)    NOT NULL,
    description         TEXT,
    domain              VARCHAR(50)     NOT NULL,  -- 'dispatch', 'fee', '3pd_routing'
    start_date          DATE            NOT NULL,
    end_date            DATE,
    status              VARCHAR(20)     NOT NULL,  -- 'running', 'completed', 'paused'
    control_config      JSONB,
    treatment_config    JSONB,
    primary_metric      VARCHAR(60)     NOT NULL,
    success_threshold   NUMERIC(5,4),
    created_by          VARCHAR(60)
);

-- -----------------------------------------------------------------------------
-- FEE_CONFIG_HISTORY — Fee structure change log
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS fee_config_history (
    config_id           SERIAL          PRIMARY KEY,
    effective_date      DATE            NOT NULL,
    zone_id             VARCHAR(20)     NOT NULL,
    fee_type            VARCHAR(30)     NOT NULL,  -- 'distance', 'priority', 'surge'
    fee_formula         VARCHAR(200)    NOT NULL,  -- e.g. '0.50 * distance_miles + 1.00'
    min_fee             NUMERIC(6,2),
    max_fee             NUMERIC(6,2),
    created_by          VARCHAR(60),
    notes               TEXT
);

-- -----------------------------------------------------------------------------
-- DAILY_KPI_SNAPSHOT — Materialized daily rollup for dashboards
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS daily_kpi_snapshot (
    snapshot_date       DATE            NOT NULL,
    warehouse_id        VARCHAR(20)     NOT NULL,
    total_orders        INT             NOT NULL,
    completed_orders    INT             NOT NULL,
    cancelled_orders    INT             NOT NULL,
    dnr_orders          INT             NOT NULL,
    batched_orders      INT             NOT NULL,
    own_fleet_orders    INT             NOT NULL,
    third_party_orders  INT             NOT NULL,
    total_delivery_cost NUMERIC(12,2)   NOT NULL,
    dcpo                NUMERIC(8,4)    NOT NULL,  -- Delivery Cost Per Order
    batch_rate          NUMERIC(5,4)    NOT NULL,
    cancellation_rate   NUMERIC(5,4)    NOT NULL,
    dnr_rate            NUMERIC(5,4)    NOT NULL,
    defect_rate         NUMERIC(5,4)    NOT NULL,
    total_fee_revenue   NUMERIC(12,2)   NOT NULL,
    fee_revenue_per_order NUMERIC(8,4)  NOT NULL,
    net_delivery_cost   NUMERIC(12,2)   NOT NULL,  -- total_cost - fee_revenue
    PRIMARY KEY (snapshot_date, warehouse_id)
);

-- -----------------------------------------------------------------------------
-- INDEXES for query performance
-- -----------------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_orders_created_at       ON orders (created_at);
CREATE INDEX IF NOT EXISTS idx_orders_warehouse        ON orders (warehouse_id, created_at);
CREATE INDEX IF NOT EXISTS idx_orders_partner          ON orders (partner_id) WHERE partner_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_orders_experiment       ON orders (experiment_id) WHERE experiment_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_orders_batch            ON orders (batch_id) WHERE batch_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_orders_status           ON orders (order_status, created_at);
CREATE INDEX IF NOT EXISTS idx_defects_order           ON delivery_defects (order_id);
CREATE INDEX IF NOT EXISTS idx_defects_type_date       ON delivery_defects (defect_type, reported_at);
CREATE INDEX IF NOT EXISTS idx_partner_ledger_date     ON partner_cost_ledger (report_date, partner_id);
CREATE INDEX IF NOT EXISTS idx_kpi_snapshot_date       ON daily_kpi_snapshot (snapshot_date DESC);
