-- =============================================================================
-- 04_defect_tracking.sql
-- Delivery Defect Tracking: Cancellations, DNRs, Root Cause Analysis
-- =============================================================================

-- -----------------------------------------------------------------------------
-- VIEW: v_defect_summary_daily
-- Daily defect rollup — feeds cancellation & DNR rate dashboard tiles
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_defect_summary_daily AS
SELECT
    DATE_TRUNC('day', o.created_at)::DATE                AS report_date,
    o.warehouse_id,
    o.dispatch_type,

    -- Cancellations
    COUNT(*) FILTER (WHERE o.order_status = 'cancelled')  AS cancellations,
    ROUND(
        COUNT(*) FILTER (WHERE o.order_status = 'cancelled')::NUMERIC
        / NULLIF(COUNT(*), 0), 4
    )                                                     AS cancellation_rate,

    -- DNRs
    COUNT(*) FILTER (WHERE o.order_status = 'dnr')        AS dnr_count,
    ROUND(
        COUNT(*) FILTER (WHERE o.order_status = 'dnr')::NUMERIC
        / NULLIF(COUNT(*), 0), 4
    )                                                     AS dnr_rate,

    -- Combined defect rate
    ROUND(
        COUNT(*) FILTER (
            WHERE o.order_status IN ('cancelled', 'dnr')
        )::NUMERIC / NULLIF(COUNT(*), 0), 4
    )                                                     AS total_defect_rate,

    -- Financial cost of defects
    COALESCE(SUM(d.defect_cost), 0)                       AS total_defect_cost,
    ROUND(
        COALESCE(SUM(d.defect_cost), 0)
        / NULLIF(COUNT(*) FILTER (
            WHERE o.order_status IN ('cancelled', 'dnr')
        ), 0), 2
    )                                                     AS avg_defect_cost,

    COUNT(*)                                              AS total_orders

FROM orders o
LEFT JOIN delivery_defects d ON o.order_id = d.order_id
GROUP BY 1, 2, 3;

-- -----------------------------------------------------------------------------
-- VIEW: v_cancellation_root_cause
-- Root cause breakdown for cancellations — drives systemic reduction efforts
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_cancellation_root_cause AS
SELECT
    DATE_TRUNC('week', o.created_at)::DATE               AS week_start,
    o.warehouse_id,
    COALESCE(o.cancellation_reason, 'unknown')           AS root_cause,
    o.dispatch_type,
    o.partner_id,

    COUNT(*)                                             AS cancellation_count,
    ROUND(
        COUNT(*)::NUMERIC
        / SUM(COUNT(*)) OVER (
            PARTITION BY DATE_TRUNC('week', o.created_at), o.warehouse_id
        ), 4
    )                                                    AS pct_of_warehouse_cancellations,

    COALESCE(SUM(d.defect_cost), 0)                      AS total_defect_cost,
    ROUND(AVG(d.defect_cost), 2)                         AS avg_defect_cost_per_cancellation,

    -- Is this root cause trending up?
    COUNT(*) - LAG(COUNT(*)) OVER (
        PARTITION BY o.warehouse_id,
                     COALESCE(o.cancellation_reason, 'unknown')
        ORDER BY DATE_TRUNC('week', o.created_at)
    )                                                    AS wow_change

FROM orders o
LEFT JOIN delivery_defects d ON o.order_id = d.order_id
WHERE o.order_status = 'cancelled'
GROUP BY 1, 2, 3, 4, 5;

-- -----------------------------------------------------------------------------
-- VIEW: v_dnr_root_cause
-- Root cause breakdown for Did-Not-Receive (DNR) defects
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_dnr_root_cause AS
SELECT
    DATE_TRUNC('week', o.created_at)::DATE               AS week_start,
    o.warehouse_id,
    COALESCE(o.dnr_reason, 'unknown')                    AS root_cause,
    o.dispatch_type,

    COUNT(*)                                             AS dnr_count,
    ROUND(
        COUNT(*)::NUMERIC
        / SUM(COUNT(*)) OVER (
            PARTITION BY DATE_TRUNC('week', o.created_at), o.warehouse_id
        ), 4
    )                                                    AS pct_of_warehouse_dnrs,

    COALESCE(SUM(d.defect_cost), 0)                      AS total_defect_cost,
    ROUND(AVG(d.defect_cost), 2)                         AS avg_dnr_cost,

    -- Resolution rate
    ROUND(
        COUNT(*) FILTER (WHERE d.resolved = TRUE)::NUMERIC
        / NULLIF(COUNT(*), 0), 4
    )                                                    AS resolution_rate

FROM orders o
LEFT JOIN delivery_defects d ON o.order_id = d.order_id
WHERE o.order_status = 'dnr'
GROUP BY 1, 2, 3, 4;

-- -----------------------------------------------------------------------------
-- VIEW: v_defect_anomaly_detection
-- Flags warehouses + dispatch types with statistically abnormal defect rates
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_defect_anomaly_detection AS
WITH daily_rates AS (
    SELECT
        report_date,
        warehouse_id,
        dispatch_type,
        total_defect_rate,
        cancellation_rate,
        dnr_rate,
        total_orders
    FROM v_defect_summary_daily
    WHERE report_date >= CURRENT_DATE - INTERVAL '60 days'
),
stats AS (
    SELECT
        warehouse_id,
        dispatch_type,
        AVG(total_defect_rate)                           AS avg_defect_rate,
        STDDEV(total_defect_rate)                        AS stddev_defect_rate,
        PERCENTILE_CONT(0.95) WITHIN GROUP (
            ORDER BY total_defect_rate
        )                                                AS p95_defect_rate
    FROM daily_rates
    GROUP BY 1, 2
)
SELECT
    d.report_date,
    d.warehouse_id,
    d.dispatch_type,
    d.total_defect_rate,
    s.avg_defect_rate,
    s.p95_defect_rate,
    ROUND(
        (d.total_defect_rate - s.avg_defect_rate)
        / NULLIF(s.stddev_defect_rate, 0), 2
    )                                                    AS z_score,
    d.cancellation_rate,
    d.dnr_rate,
    d.total_orders,
    CASE
        WHEN d.total_defect_rate > s.p95_defect_rate    THEN 'ANOMALY'
        WHEN d.total_defect_rate > s.avg_defect_rate * 1.20 THEN 'ELEVATED'
        ELSE 'NORMAL'
    END                                                  AS defect_flag
FROM daily_rates d
JOIN stats s
    ON d.warehouse_id = s.warehouse_id
    AND d.dispatch_type = s.dispatch_type
WHERE d.total_defect_rate > s.avg_defect_rate * 1.10
ORDER BY d.report_date DESC, d.total_defect_rate DESC;

-- -----------------------------------------------------------------------------
-- QUERY: Defect cost by warehouse — last 30 days (for leadership reporting)
-- -----------------------------------------------------------------------------
SELECT
    o.warehouse_id,
    COUNT(*) FILTER (WHERE o.order_status = 'cancelled')      AS cancellations,
    COUNT(*) FILTER (WHERE o.order_status = 'dnr')            AS dnrs,
    ROUND(SUM(d.defect_cost), 2)                              AS total_defect_cost,
    ROUND(
        SUM(d.defect_cost) / NULLIF(COUNT(*), 0), 4
    )                                                         AS defect_cost_per_order,
    ROUND(
        COUNT(*) FILTER (WHERE o.order_status IN ('cancelled', 'dnr'))::NUMERIC
        / NULLIF(COUNT(*), 0), 4
    )                                                         AS defect_rate
FROM orders o
JOIN delivery_defects d ON o.order_id = d.order_id
WHERE o.created_at >= CURRENT_DATE - INTERVAL '30 days'
GROUP BY 1
ORDER BY total_defect_cost DESC;
