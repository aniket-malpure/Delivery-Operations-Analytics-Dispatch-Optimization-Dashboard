# dispatch.explore.lkml
# ======================
# LookML Explores and View definitions for Dispatch, Defects, Partners, and Fees.
# Each dimension and measure maps directly to the SQL views in sql/02-06_*.sql

# ============================================================================
# VIEW: dispatch_kpis  (from daily_kpi_snapshot)
# ============================================================================
view: dispatch_kpis {
  sql_table_name: daily_kpi_snapshot ;;

  # --- Dimensions ---

  dimension: snapshot_date {
    type:        date
    datatype:    date
    sql:         ${TABLE}.snapshot_date ;;
    label:       "Date"
  }

  dimension: warehouse_id {
    type:        string
    sql:         ${TABLE}.warehouse_id ;;
    label:       "Warehouse"
  }

  dimension: dispatch_type {
    type:        string
    sql:         ${TABLE}.dispatch_type ;;
    label:       "Dispatch Type"
  }

  # --- Measures: Volume ---

  measure: total_orders {
    type:        sum
    sql:         ${TABLE}.total_orders ;;
    label:       "Total Orders"
    value_format_name: decimal_0
  }

  measure: completed_orders {
    type:        sum
    sql:         ${TABLE}.completed_orders ;;
    label:       "Completed Orders"
  }

  measure: cancelled_orders {
    type:        sum
    sql:         ${TABLE}.cancelled_orders ;;
    label:       "Cancellations"
    value_format_name: decimal_0
  }

  measure: dnr_orders {
    type:        sum
    sql:         ${TABLE}.dnr_orders ;;
    label:       "DNR Orders"
    value_format_name: decimal_0
  }

  measure: batched_orders {
    type:        sum
    sql:         ${TABLE}.batched_orders ;;
    label:       "Batched Orders"
  }

  # --- Measures: Cost ---

  measure: avg_dcpo {
    type:        average
    sql:         ${TABLE}.dcpo ;;
    label:       "Avg DCPO"
    description: "Average Delivery Cost Per Order"
    value_format_name: usd_0
  }

  measure: avg_net_dcpo {
    type:        average
    sql:         ${TABLE}.net_delivery_cost / NULLIF(${TABLE}.completed_orders, 0) ;;
    label:       "Avg Net DCPO (after fees)"
    value_format_name: usd_0
    required_access_grants: [ops_leadership]
  }

  measure: total_delivery_cost {
    type:        sum
    sql:         ${TABLE}.total_delivery_cost ;;
    label:       "Total Delivery Cost"
    value_format_name: usd
    required_access_grants: [ops_leadership]
  }

  # --- Measures: Rates ---

  measure: cancellation_rate {
    type:        average
    sql:         ${TABLE}.cancellation_rate ;;
    label:       "Cancellation Rate"
    value_format_name: percent_2
  }

  measure: dnr_rate {
    type:        average
    sql:         ${TABLE}.dnr_rate ;;
    label:       "DNR Rate"
    value_format_name: percent_2
  }

  measure: defect_rate {
    type:        average
    sql:         ${TABLE}.defect_rate ;;
    label:       "Total Defect Rate"
    value_format_name: percent_2
  }

  measure: batch_rate {
    type:        average
    sql:         ${TABLE}.batch_rate ;;
    label:       "Batch Rate"
    value_format_name: percent_1
  }

  # --- Measures: Fee Revenue ---

  measure: total_fee_revenue {
    type:        sum
    sql:         ${TABLE}.total_fee_revenue ;;
    label:       "Total Fee Revenue"
    value_format_name: usd
  }

  measure: avg_fee_per_order {
    type:        average
    sql:         ${TABLE}.fee_revenue_per_order ;;
    label:       "Avg Fee Revenue / Order"
    value_format_name: usd_0
  }
}


# ============================================================================
# VIEW: partner_reliability  (from v_3pd_partner_summary)
# ============================================================================
view: partner_reliability {
  sql_table_name: public.v_3pd_partner_summary ;;

  dimension: week_start {
    type:        date
    datatype:    date
    sql:         ${TABLE}.week_start ;;
    label:       "Week"
  }

  dimension: partner_id {
    type:        string
    sql:         ${TABLE}.partner_id ;;
    label:       "Partner"
    description: "uber_direct | doordash_drive"
  }

  dimension: warehouse_id {
    type:        string
    sql:         ${TABLE}.warehouse_id ;;
    label:       "Warehouse"
  }

  measure: total_dispatched {
    type:        sum
    sql:         ${TABLE}.total_dispatched ;;
    label:       "Orders Dispatched to Partner"
  }

  measure: avg_reliability_rate {
    type:        average
    sql:         ${TABLE}.reliability_rate ;;
    label:       "Partner Reliability Rate"
    value_format_name: percent_2
  }

  measure: avg_cost_per_delivery {
    type:        average
    sql:         ${TABLE}.avg_cost_per_completed ;;
    label:       "Avg Cost per Delivery"
    value_format_name: usd_0
    required_access_grants: [ops_leadership]
  }

  measure: true_cost_per_delivery {
    type:        average
    sql:         ${TABLE}.true_cost_per_delivery ;;
    label:       "True Cost per Delivery (incl. defects)"
    value_format_name: usd_0
    required_access_grants: [ops_leadership]
  }
}


# ============================================================================
# VIEW: defect_tracking  (from v_defect_summary_daily)
# ============================================================================
view: defect_tracking {
  sql_table_name: public.v_defect_summary_daily ;;

  dimension: report_date {
    type:        date
    datatype:    date
    sql:         ${TABLE}.report_date ;;
    label:       "Date"
  }

  dimension: warehouse_id {
    type:        string
    sql:         ${TABLE}.warehouse_id ;;
    label:       "Warehouse"
  }

  dimension: dispatch_type {
    type:        string
    sql:         ${TABLE}.dispatch_type ;;
    label:       "Dispatch Type"
  }

  measure: total_defect_cost {
    type:        sum
    sql:         ${TABLE}.total_defect_cost ;;
    label:       "Total Defect Cost"
    value_format_name: usd
    required_access_grants: [ops_leadership]
  }

  measure: avg_cancellation_rate {
    type:        average
    sql:         ${TABLE}.cancellation_rate ;;
    label:       "Avg Cancellation Rate"
    value_format_name: percent_2
  }

  measure: avg_dnr_rate {
    type:        average
    sql:         ${TABLE}.dnr_rate ;;
    label:       "Avg DNR Rate"
    value_format_name: percent_2
  }
}


# ============================================================================
# VIEW: fee_revenue  (from v_fee_revenue_daily)
# ============================================================================
view: fee_revenue {
  sql_table_name: public.v_fee_revenue_daily ;;

  dimension: report_date {
    type:        date
    datatype:    date
    sql:         ${TABLE}.report_date ;;
    label:       "Date"
  }

  dimension: warehouse_id {
    type:        string
    sql:         ${TABLE}.warehouse_id ;;
    label:       "Warehouse"
  }

  dimension: delivery_zone_id {
    type:        string
    sql:         ${TABLE}.delivery_zone_id ;;
    label:       "Delivery Zone"
  }

  measure: total_priority_fee_revenue {
    type:        sum
    sql:         ${TABLE}.priority_fee_revenue ;;
    label:       "Priority Fee Revenue"
    value_format_name: usd
  }

  measure: total_distance_fee_revenue {
    type:        sum
    sql:         ${TABLE}.distance_fee_revenue ;;
    label:       "Distance Fee Revenue"
    value_format_name: usd
  }

  measure: avg_priority_fee_attach_rate {
    type:        average
    sql:         ${TABLE}.priority_fee_attach_rate ;;
    label:       "Priority Fee Attach Rate"
    value_format_name: percent_1
  }

  measure: avg_fee_cost_offset {
    type:        average
    sql:         ${TABLE}.fee_cost_offset_rate ;;
    label:       "Fee Cost Offset Rate"
    value_format_name: percent_2
  }
}


# ============================================================================
# EXPLORE: dispatch_operations
# Primary explore — joins all views for cross-domain analysis
# ============================================================================
explore: dispatch_kpis {
  label:       "Dispatch Operations"
  description: "DCPO, batching, defects, partner reliability, and fee revenue"

  join: defect_tracking {
    type:        left_outer
    sql_on:      ${dispatch_kpis.snapshot_date} = ${defect_tracking.report_date}
                 AND ${dispatch_kpis.warehouse_id} = ${defect_tracking.warehouse_id} ;;
    relationship: many_to_one
  }

  join: fee_revenue {
    type:        left_outer
    sql_on:      ${dispatch_kpis.snapshot_date} = ${fee_revenue.report_date}
                 AND ${dispatch_kpis.warehouse_id} = ${fee_revenue.warehouse_id} ;;
    relationship: many_to_many
  }
}

explore: partner_reliability {
  label:       "3PD Partner Performance"
  description: "Cost, reliability, and defect analysis for Uber Direct and DoorDash Drive"
}
