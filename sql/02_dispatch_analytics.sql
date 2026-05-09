-- =============================================================================
-- 02_dispatch_analytics.sql
-- Dispatch Efficiency, Batching KPIs, and Delivery Cost Per Order (DCPO)
-- =============================================================================

-- -----------------------------------------------------------------------------
-- VIEW: v_dispatch_daily
-- Daily dispatch summary per warehouse — primary operational view
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_dispatch_daily AS
SELECT
    DATE_TRUNC('day', o.created_at)::DATE           AS report_date,
    o.warehouse_id,

    -- Volume
    COUNT(*)                                         AS total_orders,
    COUNT(*) FILTER (WHERE o.order_status = 'completed')    AS completed_orders,
    COUNT(*) FILTER (WHERE o.order_status = 'cancelled')    AS cancelled_orders,
    COUNT(*) FILTER (WHERE o.order_status = 'dnr')          AS dnr_orders,

    -- Dispatch type split
    COUNT(*) FILTER (WHERE o.dispatch_type = 'own_fleet')   AS own_fleet_orders,
    COUNT(*) FILTER (WHERE o.dispatch_type = '3pd')         AS third_party_orders,

    -- Batching metrics
    COUNT(*) FILTER (WHERE o.batch_id IS NOT NULL)          AS batched_orders,
    ROUND(
        COUNT(*) FILTER (WHERE o.batch_id IS NOT NULL)::NUMERIC
        / NULLIF(COUNT(*), 0), 4
    )                                                AS batch_rate,
    AVG(b.order_count) FILTER (WHERE b.order_count > 1)     AS avg_batch_size,

    -- Cost metrics
    SUM(o.base_delivery_cost)                        AS total_raw_cost,
    SUM(o.total_fee_collected)                       AS total_fee_revenue,
    SUM(o.base_delivery_cost) - SUM(o.total_fee_collected)  AS net_delivery_cost,

    -- DCPO: Delivery Cost Per Order (the primary financial KPI)
    ROUND(
        SUM(o.base_delivery_cost)::NUMERIC
        / NULLIF(COUNT(*) FILTER (WHERE o.order_status = 'completed'), 0), 4
    )                                                AS dcpo,

    -- Net DCPO (after fee offsets)
    ROUND(
        (SUM(o.base_delivery_cost) - SUM(o.total_fee_collected))::NUMERIC
        / NULLIF(COUNT(*) FILTER (WHERE o.order_status = 'completed'), 0), 4
    )                                                AS net_dcpo,

    -- Distance
    AVG(o.distance_miles)                            AS avg_distance_miles,
    SUM(o.distance_miles)                            AS total_distance_miles,

    -- Defect rates
    ROUND(
        COUNT(*) FILTER (WHERE o.order_status = 'cancelled')::NUMERIC
        / NULLIF(COUNT(*), 0), 4
    )                                                AS cancellation_rate,
    ROUND(
        COUNT(*) FILTER (WHERE o.order_status = 'dnr')::NUMERIC
        / NULLIF(COUNT(*), 0), 4
    )                                                AS dnr_rate

FROM orders o
LEFT JOIN batches b ON o.batch_id = b.batch_id
GROUP BY 1, 2;

-- -----------------------------------------------------------------------------
-- VIEW: v_dcpo_trend_7d
-- 7-day rolling DCPO with WoW change — used for anomaly monitoring
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_dcpo_trend_7d AS
WITH daily AS (
    SELECT
        report_date,
        warehouse_id,
        dcpo,
        net_dcpo,
        total_orders,
        batch_rate
    FROM v_dispatch_daily
),
windowed AS (
    SELECT
        report_date,
        warehouse_id,
        dcpo,
        net_dcpo,
        total_orders,
        batch_rate,
        AVG(dcpo) OVER (
            PARTITION BY warehouse_id
            ORDER BY report_date
            ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
        )                                            AS dcpo_7d_avg,
        AVG(net_dcpo) OVER (
            PARTITION BY warehouse_id
            ORDER BY report_date
            ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
        )                                            AS net_dcpo_7d_avg,
        LAG(dcpo, 7) OVER (
            PARTITION BY warehouse_id ORDER BY report_date
        )                                            AS dcpo_prior_week
    FROM daily
)
SELECT
    report_date,
    warehouse_id,
    dcpo,
    net_dcpo,
    dcpo_7d_avg,
    net_dcpo_7d_avg,
    dcpo_prior_week,
    ROUND(
        (dcpo - dcpo_prior_week) / NULLIF(dcpo_prior_week, 0), 4
    )                                                AS dcpo_wow_pct_change,
    CASE
        WHEN dcpo > dcpo_7d_avg * 1.15 THEN 'SPIKE'
        WHEN dcpo < dcpo_7d_avg * 0.85 THEN 'DIP'
        ELSE 'NORMAL'
    END                                              AS dcpo_anomaly_flag,
    total_orders,
    batch_rate
FROM windowed;

-- -----------------------------------------------------------------------------
-- VIEW: v_batching_efficiency
-- Batch-level efficiency — measures cost savings from batching
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_batching_efficiency AS
SELECT
    DATE_TRUNC('week', b.created_at)::DATE           AS week_start,
    b.warehouse_id,
    b.dispatch_type,
    b.partner_id,

    COUNT(*)                                         AS total_batches,
    SUM(b.order_count)                               AS total_orders_in_batches,
    AVG(b.order_count)                               AS avg_orders_per_batch,
    MAX(b.order_count)                               AS max_batch_size,

    SUM(b.batch_cost)                                AS total_batch_cost,
    ROUND(SUM(b.batch_cost) / NULLIF(SUM(b.order_count), 0), 4)
                                                     AS cost_per_order_batched,

    -- Efficiency ratio vs single-order baseline ($8.50 assumed baseline)
    ROUND(
        1 - (SUM(b.batch_cost) / NULLIF(SUM(b.order_count), 0)) / 8.50, 4
    )                                                AS batch_savings_rate,

    SUM(b.total_distance_miles)                      AS total_distance_miles,
    ROUND(
        SUM(b.total_distance_miles) / NULLIF(SUM(b.order_count), 0), 2
    )                                                AS avg_distance_per_order

FROM batches b
WHERE b.batch_status = 'completed'
GROUP BY 1, 2, 3, 4;

-- -----------------------------------------------------------------------------
-- QUERY: DCPO by delivery zone — identify high-cost zones
-- -----------------------------------------------------------------------------
-- Run ad-hoc to surface zones driving DCPO above threshold
SELECT
    o.delivery_zone_id,
    o.warehouse_id,
    COUNT(*)                                                 AS orders,
    ROUND(AVG(o.base_delivery_cost), 2)                      AS avg_delivery_cost,
    ROUND(AVG(o.distance_miles), 2)                          AS avg_distance,
    ROUND(
        SUM(o.base_delivery_cost) / NULLIF(COUNT(*), 0), 4
    )                                                        AS zone_dcpo,
    ROUND(AVG(o.total_fee_collected), 2)                     AS avg_fee_collected,
    ROUND(
        COUNT(*) FILTER (WHERE o.order_status != 'completed')::NUMERIC
        / NULLIF(COUNT(*), 0), 4
    )                                                        AS defect_rate
FROM orders o
WHERE o.created_at >= CURRENT_DATE - INTERVAL '30 days'
  AND o.order_status IN ('completed', 'cancelled', 'dnr')
GROUP BY 1, 2
HAVING COUNT(*) >= 50                                        -- minimum volume filter
ORDER BY zone_dcpo DESC;

-- -----------------------------------------------------------------------------
-- STORED PROCEDURE: refresh_daily_kpi_snapshot
-- Materializes v_dispatch_daily into daily_kpi_snapshot for Looker performance
-- -----------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE refresh_daily_kpi_snapshot(target_date DATE DEFAULT CURRENT_DATE - 1)
LANGUAGE plpgsql AS $$
BEGIN
    DELETE FROM daily_kpi_snapshot WHERE snapshot_date = target_date;

    INSERT INTO daily_kpi_snapshot (
        snapshot_date, warehouse_id, total_orders, completed_orders,
        cancelled_orders, dnr_orders, batched_orders, own_fleet_orders,
        third_party_orders, total_delivery_cost, dcpo, batch_rate,
        cancellation_rate, dnr_rate, defect_rate, total_fee_revenue,
        fee_revenue_per_order, net_delivery_cost
    )
    SELECT
        report_date,
        warehouse_id,
        total_orders,
        completed_orders,
        cancelled_orders,
        dnr_orders,
        batched_orders,
        own_fleet_orders,
        third_party_orders,
        total_raw_cost,
        dcpo,
        batch_rate,
        cancellation_rate,
        dnr_rate,
        ROUND((cancellation_rate + dnr_rate), 4)            AS defect_rate,
        total_fee_revenue,
        ROUND(total_fee_revenue / NULLIF(completed_orders, 0), 4) AS fee_revenue_per_order,
        net_delivery_cost
    FROM v_dispatch_daily
    WHERE report_date = target_date;

    RAISE NOTICE 'KPI snapshot refreshed for %', target_date;
END;
$$;
