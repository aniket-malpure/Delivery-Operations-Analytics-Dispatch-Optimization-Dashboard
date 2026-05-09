-- =============================================================================
-- 05_fee_revenue.sql
-- Fee Strategy Analytics: Priority Fees, Distance-Based Fees, Revenue Optimization
-- =============================================================================

-- -----------------------------------------------------------------------------
-- VIEW: v_fee_revenue_daily
-- Daily fee revenue breakdown — tracks contribution against delivery cost
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_fee_revenue_daily AS
SELECT
    DATE_TRUNC('day', o.created_at)::DATE                AS report_date,
    o.warehouse_id,
    o.delivery_zone_id,

    COUNT(*) FILTER (WHERE o.order_status = 'completed') AS completed_orders,

    -- Fee revenue components
    SUM(o.priority_fee)
        FILTER (WHERE o.order_status = 'completed')      AS priority_fee_revenue,
    SUM(o.distance_fee)
        FILTER (WHERE o.order_status = 'completed')      AS distance_fee_revenue,
    SUM(o.total_fee_collected)
        FILTER (WHERE o.order_status = 'completed')      AS total_fee_revenue,

    -- Per-order averages
    ROUND(
        AVG(o.priority_fee) FILTER (WHERE o.priority_fee > 0), 2
    )                                                    AS avg_priority_fee_when_charged,
    ROUND(
        AVG(o.distance_fee) FILTER (WHERE o.distance_fee > 0), 2
    )                                                    AS avg_distance_fee_when_charged,

    -- Fee attachment rates
    ROUND(
        COUNT(*) FILTER (WHERE o.priority_fee > 0 AND o.order_status = 'completed')::NUMERIC
        / NULLIF(COUNT(*) FILTER (WHERE o.order_status = 'completed'), 0), 4
    )                                                    AS priority_fee_attach_rate,
    ROUND(
        COUNT(*) FILTER (WHERE o.distance_fee > 0 AND o.order_status = 'completed')::NUMERIC
        / NULLIF(COUNT(*) FILTER (WHERE o.order_status = 'completed'), 0), 4
    )                                                    AS distance_fee_attach_rate,

    -- Fee offset against delivery cost
    ROUND(
        SUM(o.total_fee_collected) FILTER (WHERE o.order_status = 'completed')
        / NULLIF(SUM(o.base_delivery_cost) FILTER (WHERE o.order_status = 'completed'), 0), 4
    )                                                    AS fee_cost_offset_rate,

    -- Net DCPO after fee offsets
    ROUND(
        (SUM(o.base_delivery_cost) - SUM(o.total_fee_collected))
        FILTER (WHERE o.order_status = 'completed')
        / NULLIF(COUNT(*) FILTER (WHERE o.order_status = 'completed'), 0), 4
    )                                                    AS net_dcpo

FROM orders o
GROUP BY 1, 2, 3;

-- -----------------------------------------------------------------------------
-- VIEW: v_fee_vs_retention
-- Assesses whether higher fees correlate with reduced repeat order rates
-- Balances revenue vs long-term volume protection
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_fee_vs_retention AS
WITH customer_fee_buckets AS (
    SELECT
        o.customer_id,
        o.delivery_zone_id,
        CASE
            WHEN o.total_fee_collected = 0              THEN 'no_fee'
            WHEN o.total_fee_collected < 1.50           THEN 'low_fee'
            WHEN o.total_fee_collected BETWEEN 1.50 AND 3.00 THEN 'mid_fee'
            ELSE 'high_fee'
        END                                             AS fee_tier,
        o.total_fee_collected,
        o.created_at::DATE                              AS order_date
    FROM orders o
    WHERE o.order_status = 'completed'
),
repeat_signals AS (
    SELECT
        a.customer_id,
        a.fee_tier,
        a.delivery_zone_id,
        a.total_fee_collected,
        CASE
            WHEN MIN(b.order_date) IS NOT NULL THEN TRUE ELSE FALSE
        END                                             AS repurchased_within_14d
    FROM customer_fee_buckets a
    LEFT JOIN customer_fee_buckets b
        ON a.customer_id = b.customer_id
        AND b.order_date > a.order_date
        AND b.order_date <= a.order_date + INTERVAL '14 days'
    GROUP BY 1, 2, 3, 4
)
SELECT
    fee_tier,
    delivery_zone_id,
    COUNT(*)                                            AS customer_orders,
    ROUND(AVG(total_fee_collected), 2)                  AS avg_fee,
    ROUND(AVG(repurchased_within_14d::INT), 4)          AS repurchase_rate_14d
FROM repeat_signals
GROUP BY 1, 2
ORDER BY delivery_zone_id, fee_tier;

-- -----------------------------------------------------------------------------
-- VIEW: v_distance_fee_optimization
-- Per-zone distance-fee performance — identifies under- and over-priced zones
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_distance_fee_optimization AS
SELECT
    o.delivery_zone_id,
    o.warehouse_id,
    ROUND(AVG(o.distance_miles), 2)                      AS avg_distance,
    ROUND(AVG(o.base_delivery_cost), 2)                  AS avg_delivery_cost,
    ROUND(AVG(o.distance_fee), 2)                        AS avg_distance_fee_collected,
    ROUND(
        AVG(o.distance_fee) / NULLIF(AVG(o.distance_miles), 0), 4
    )                                                    AS fee_per_mile,
    ROUND(
        AVG(o.base_delivery_cost) / NULLIF(AVG(o.distance_miles), 0), 4
    )                                                    AS cost_per_mile,

    -- Gap: how much cost is unrecovered per mile
    ROUND(
        (AVG(o.base_delivery_cost) - AVG(o.distance_fee))
        / NULLIF(AVG(o.distance_miles), 0), 4
    )                                                    AS unrecovered_cost_per_mile,

    COUNT(*)                                             AS total_orders,
    ROUND(
        COUNT(*) FILTER (WHERE o.order_status IN ('cancelled', 'dnr'))::NUMERIC
        / NULLIF(COUNT(*), 0), 4
    )                                                    AS defect_rate

FROM orders o
WHERE o.created_at >= CURRENT_DATE - INTERVAL '30 days'
  AND o.order_status = 'completed'
GROUP BY 1, 2
HAVING COUNT(*) >= 100
ORDER BY unrecovered_cost_per_mile DESC;

-- -----------------------------------------------------------------------------
-- QUERY: Incremental revenue potential from fee uplift scenarios
-- Run to model impact of fee changes before A/B test
-- -----------------------------------------------------------------------------
WITH scenarios AS (
    SELECT
        'baseline'                                      AS scenario,
        SUM(total_fee_collected)                        AS projected_revenue
    FROM orders
    WHERE order_status = 'completed'
      AND created_at >= CURRENT_DATE - INTERVAL '30 days'

    UNION ALL

    -- Scenario: +$0.25 on distance fee for zones > 3 miles
    SELECT
        '+$0.25_distance_uplift_3mi_zones'              AS scenario,
        SUM(
            total_fee_collected
            + CASE WHEN distance_miles > 3.0 THEN 0.25 ELSE 0 END
        )                                               AS projected_revenue
    FROM orders
    WHERE order_status = 'completed'
      AND created_at >= CURRENT_DATE - INTERVAL '30 days'

    UNION ALL

    -- Scenario: +$0.50 priority fee attach to all orders
    SELECT
        '+$0.50_priority_all_orders'                    AS scenario,
        SUM(total_fee_collected + 0.50)                 AS projected_revenue
    FROM orders
    WHERE order_status = 'completed'
      AND created_at >= CURRENT_DATE - INTERVAL '30 days'
)
SELECT
    scenario,
    ROUND(projected_revenue, 2)                         AS total_revenue_30d,
    ROUND(
        projected_revenue - FIRST_VALUE(projected_revenue) OVER (ORDER BY scenario DESC),
        2
    )                                                   AS incremental_vs_baseline
FROM scenarios
ORDER BY projected_revenue DESC;
