-- =============================================================================
-- 06_ab_experiment_results.sql
-- A/B Experiment Results: Dispatch Settings, Fee Structures, Partner Incentives
-- =============================================================================

-- -----------------------------------------------------------------------------
-- VIEW: v_experiment_results
-- Primary experiment result aggregation — control vs treatment per metric
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_experiment_results AS
SELECT
    e.experiment_id,
    e.experiment_name,
    e.domain,
    e.primary_metric,
    e.start_date,
    e.end_date,
    e.status,
    o.experiment_group,

    -- Volume
    COUNT(*)                                             AS orders,
    COUNT(DISTINCT o.customer_id)                        AS unique_customers,

    -- DCPO
    ROUND(
        SUM(o.base_delivery_cost) / NULLIF(COUNT(*), 0), 4
    )                                                    AS avg_dcpo,

    -- Defect rates
    ROUND(
        COUNT(*) FILTER (WHERE o.order_status = 'cancelled')::NUMERIC
        / NULLIF(COUNT(*), 0), 4
    )                                                    AS cancellation_rate,
    ROUND(
        COUNT(*) FILTER (WHERE o.order_status = 'dnr')::NUMERIC
        / NULLIF(COUNT(*), 0), 4
    )                                                    AS dnr_rate,

    -- Fee revenue
    ROUND(
        SUM(o.total_fee_collected)
        FILTER (WHERE o.order_status = 'completed')
        / NULLIF(COUNT(*) FILTER (WHERE o.order_status = 'completed'), 0), 4
    )                                                    AS avg_fee_per_order,

    -- Batching
    ROUND(
        COUNT(*) FILTER (WHERE o.batch_id IS NOT NULL)::NUMERIC
        / NULLIF(COUNT(*), 0), 4
    )                                                    AS batch_rate,

    -- Net DCPO (after fees)
    ROUND(
        (SUM(o.base_delivery_cost) - SUM(o.total_fee_collected))
        / NULLIF(COUNT(*) FILTER (WHERE o.order_status = 'completed'), 0), 4
    )                                                    AS net_dcpo

FROM experiments e
JOIN orders o ON o.experiment_id = e.experiment_id
WHERE o.experiment_group IN ('control', 'treatment')
GROUP BY 1, 2, 3, 4, 5, 6, 7, 8;

-- -----------------------------------------------------------------------------
-- VIEW: v_experiment_lift
-- Computes lift (treatment vs control) for each experiment — ready for reporting
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_experiment_lift AS
WITH control AS (
    SELECT
        experiment_id, experiment_name, domain, primary_metric,
        orders         AS control_orders,
        avg_dcpo       AS control_dcpo,
        net_dcpo       AS control_net_dcpo,
        cancellation_rate AS control_cancel_rate,
        dnr_rate       AS control_dnr_rate,
        avg_fee_per_order AS control_fee_per_order,
        batch_rate     AS control_batch_rate
    FROM v_experiment_results
    WHERE experiment_group = 'control'
),
treatment AS (
    SELECT
        experiment_id,
        orders         AS treatment_orders,
        avg_dcpo       AS treatment_dcpo,
        net_dcpo       AS treatment_net_dcpo,
        cancellation_rate AS treatment_cancel_rate,
        dnr_rate       AS treatment_dnr_rate,
        avg_fee_per_order AS treatment_fee_per_order,
        batch_rate     AS treatment_batch_rate
    FROM v_experiment_results
    WHERE experiment_group = 'treatment'
)
SELECT
    c.experiment_id,
    c.experiment_name,
    c.domain,
    c.primary_metric,
    c.control_orders,
    t.treatment_orders,

    -- DCPO lift (negative = improvement = cost reduction)
    c.control_dcpo,
    t.treatment_dcpo,
    ROUND(t.treatment_dcpo - c.control_dcpo, 4)              AS dcpo_lift_abs,
    ROUND((t.treatment_dcpo - c.control_dcpo) / NULLIF(c.control_dcpo, 0), 4)
                                                             AS dcpo_lift_pct,

    -- Net DCPO
    c.control_net_dcpo,
    t.treatment_net_dcpo,
    ROUND(t.treatment_net_dcpo - c.control_net_dcpo, 4)      AS net_dcpo_lift_abs,

    -- Cancellation lift (negative = improvement)
    c.control_cancel_rate,
    t.treatment_cancel_rate,
    ROUND(t.treatment_cancel_rate - c.control_cancel_rate, 4) AS cancel_rate_lift,

    -- DNR lift
    c.control_dnr_rate,
    t.treatment_dnr_rate,
    ROUND(t.treatment_dnr_rate - c.control_dnr_rate, 4)      AS dnr_rate_lift,

    -- Fee revenue lift (positive = improvement)
    c.control_fee_per_order,
    t.treatment_fee_per_order,
    ROUND(t.treatment_fee_per_order - c.control_fee_per_order, 4) AS fee_lift_abs,

    -- Batch rate lift
    c.control_batch_rate,
    t.treatment_batch_rate,
    ROUND(t.treatment_batch_rate - c.control_batch_rate, 4)  AS batch_rate_lift

FROM control c
JOIN treatment t USING (experiment_id);

-- -----------------------------------------------------------------------------
-- QUERY: Currently running experiments with sample sizes and runtime
-- -----------------------------------------------------------------------------
SELECT
    e.experiment_id,
    e.experiment_name,
    e.domain,
    e.primary_metric,
    e.start_date,
    CURRENT_DATE - e.start_date                         AS days_running,
    COUNT(o.order_id) FILTER (
        WHERE o.experiment_group = 'control'
    )                                                   AS control_n,
    COUNT(o.order_id) FILTER (
        WHERE o.experiment_group = 'treatment'
    )                                                   AS treatment_n,
    e.status
FROM experiments e
LEFT JOIN orders o ON o.experiment_id = e.experiment_id
WHERE e.status = 'running'
GROUP BY 1, 2, 3, 4, 5, 7
ORDER BY days_running DESC;

-- -----------------------------------------------------------------------------
-- QUERY: Experiment impact summary for leadership review
-- Combines statistical results into a single decision-ready table
-- -----------------------------------------------------------------------------
SELECT
    experiment_name,
    domain,
    primary_metric,
    control_orders + treatment_orders                   AS total_sample_size,
    ROUND(dcpo_lift_pct * 100, 2)                       AS dcpo_change_pct,
    ROUND(cancel_rate_lift * 100, 2)                    AS cancel_rate_change_pct,
    ROUND(fee_lift_abs, 4)                              AS fee_revenue_change_per_order,
    ROUND(batch_rate_lift * 100, 2)                     AS batch_rate_change_pct,
    CASE
        WHEN dcpo_lift_pct < -0.03 AND cancel_rate_lift <= 0
            THEN 'SHIP IT — strong improvement, no defect regression'
        WHEN dcpo_lift_pct < 0 AND cancel_rate_lift > 0.01
            THEN 'TRADEOFF — cheaper but higher defects, needs review'
        WHEN dcpo_lift_pct >= 0
            THEN 'NO SHIP — no DCPO improvement'
        ELSE 'REVIEW — mixed signals'
    END                                                 AS recommendation
FROM v_experiment_lift
ORDER BY ABS(dcpo_lift_pct) DESC;
