-- =============================================================================
-- 03_3pd_reliability.sql
-- Third-Party Delivery (3PD) Partner Cost & Reliability Analytics
-- Partners: Uber Direct, DoorDash Drive
-- =============================================================================

-- -----------------------------------------------------------------------------
-- VIEW: v_3pd_partner_summary
-- Weekly partner-level cost and reliability summary
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_3pd_partner_summary AS
SELECT
    DATE_TRUNC('week', o.created_at)::DATE               AS week_start,
    o.partner_id,
    o.warehouse_id,

    -- Volume
    COUNT(*)                                             AS total_dispatched,
    COUNT(*) FILTER (WHERE o.order_status = 'completed') AS completed,
    COUNT(*) FILTER (WHERE o.order_status = 'cancelled') AS cancelled,
    COUNT(*) FILTER (WHERE o.order_status = 'dnr')       AS dnr,

    -- Reliability rate
    ROUND(
        COUNT(*) FILTER (WHERE o.order_status = 'completed')::NUMERIC
        / NULLIF(COUNT(*), 0), 4
    )                                                    AS reliability_rate,

    -- Cost metrics
    SUM(o.base_delivery_cost)                            AS total_partner_cost,
    ROUND(
        AVG(o.base_delivery_cost)
        FILTER (WHERE o.order_status = 'completed'), 2
    )                                                    AS avg_cost_per_completed,

    -- Defect cost (cost of failures attributed to partner)
    SUM(d.defect_cost)                                   AS total_defect_cost,

    -- True cost including defects
    ROUND(
        (SUM(o.base_delivery_cost) + COALESCE(SUM(d.defect_cost), 0))
        / NULLIF(COUNT(*) FILTER (WHERE o.order_status = 'completed'), 0), 4
    )                                                    AS true_cost_per_delivery,

    -- Distance
    ROUND(AVG(o.distance_miles), 2)                      AS avg_distance_miles

FROM orders o
LEFT JOIN delivery_defects d
    ON o.order_id = d.order_id
WHERE o.dispatch_type = '3pd'
  AND o.partner_id IS NOT NULL
GROUP BY 1, 2, 3;

-- -----------------------------------------------------------------------------
-- VIEW: v_3pd_vs_own_fleet
-- Head-to-head cost and reliability: 3PD vs own fleet by zone
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_3pd_vs_own_fleet AS
WITH base AS (
    SELECT
        o.delivery_zone_id,
        o.warehouse_id,
        o.dispatch_type,
        o.partner_id,
        o.order_status,
        o.base_delivery_cost,
        o.distance_miles,
        d.defect_cost
    FROM orders o
    LEFT JOIN delivery_defects d ON o.order_id = d.order_id
    WHERE o.created_at >= CURRENT_DATE - INTERVAL '30 days'
)
SELECT
    delivery_zone_id,
    warehouse_id,
    dispatch_type,
    COALESCE(partner_id, 'own_fleet')                    AS partner_label,

    COUNT(*)                                             AS total_orders,
    ROUND(
        COUNT(*) FILTER (WHERE order_status = 'completed')::NUMERIC
        / NULLIF(COUNT(*), 0), 4
    )                                                    AS success_rate,

    ROUND(AVG(base_delivery_cost), 2)                    AS avg_delivery_cost,
    ROUND(AVG(distance_miles), 2)                        AS avg_distance,
    ROUND(
        AVG(base_delivery_cost) / NULLIF(AVG(distance_miles), 0), 4
    )                                                    AS cost_per_mile,

    ROUND(
        (SUM(base_delivery_cost) + COALESCE(SUM(defect_cost), 0))
        / NULLIF(COUNT(*) FILTER (WHERE order_status = 'completed'), 0), 4
    )                                                    AS true_dcpo

FROM base
GROUP BY 1, 2, 3, 4;

-- -----------------------------------------------------------------------------
-- VIEW: v_3pd_reliability_alerts
-- Surfaces partners + warehouses where reliability has dropped below threshold
-- Used to trigger operational escalation
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_3pd_reliability_alerts AS
WITH recent AS (
    SELECT
        o.partner_id,
        o.warehouse_id,
        DATE_TRUNC('day', o.created_at)::DATE            AS report_date,
        COUNT(*)                                         AS orders,
        ROUND(
            COUNT(*) FILTER (WHERE o.order_status = 'completed')::NUMERIC
            / NULLIF(COUNT(*), 0), 4
        )                                                AS daily_reliability
    FROM orders o
    WHERE o.dispatch_type = '3pd'
      AND o.partner_id IS NOT NULL
      AND o.created_at >= CURRENT_DATE - INTERVAL '14 days'
    GROUP BY 1, 2, 3
    HAVING COUNT(*) >= 10                                -- min volume for signal
),
benchmarks AS (
    SELECT
        partner_id,
        warehouse_id,
        AVG(daily_reliability)                           AS baseline_reliability,
        STDDEV(daily_reliability)                        AS reliability_stddev
    FROM recent
    GROUP BY 1, 2
)
SELECT
    r.report_date,
    r.partner_id,
    r.warehouse_id,
    r.orders,
    r.daily_reliability,
    b.baseline_reliability,
    ROUND(r.daily_reliability - b.baseline_reliability, 4) AS reliability_delta,
    CASE
        WHEN r.daily_reliability < 0.90               THEN 'CRITICAL'
        WHEN r.daily_reliability < b.baseline_reliability - 0.05 THEN 'WARNING'
        ELSE 'OK'
    END                                                  AS alert_level
FROM recent r
JOIN benchmarks b
    ON r.partner_id = b.partner_id
    AND r.warehouse_id = b.warehouse_id
WHERE r.daily_reliability < b.baseline_reliability - 0.03
   OR r.daily_reliability < 0.90
ORDER BY r.report_date DESC, alert_level;

-- -----------------------------------------------------------------------------
-- QUERY: Partner cost benchmarking — monthly comparison across partners
-- -----------------------------------------------------------------------------
SELECT
    DATE_TRUNC('month', o.created_at)::DATE              AS month,
    COALESCE(o.partner_id, 'own_fleet')                  AS partner,
    COUNT(*)                                             AS total_orders,
    ROUND(SUM(o.base_delivery_cost), 2)                  AS total_cost,
    ROUND(AVG(o.base_delivery_cost), 2)                  AS avg_cost_per_order,
    ROUND(
        COUNT(*) FILTER (WHERE o.order_status = 'completed')::NUMERIC
        / NULLIF(COUNT(*), 0), 4
    )                                                    AS success_rate,
    ROUND(
        COUNT(*) FILTER (WHERE o.order_status IN ('cancelled', 'dnr'))::NUMERIC
        / NULLIF(COUNT(*), 0), 4
    )                                                    AS defect_rate
FROM orders o
GROUP BY 1, 2
ORDER BY 1 DESC, 3 DESC;
