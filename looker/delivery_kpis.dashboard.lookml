# delivery_kpis.dashboard.lookml
# ================================
# Looker Dashboard: Delivery Operations Command Center
# Contains: DCPO trend, defect rates, partner reliability, fee revenue, experiment tracker

- dashboard: delivery_ops_command_center
  title: "Delivery Operations Command Center"
  layout: newspaper
  preferred_viewer: dashboards-next
  description: "Primary ops dashboard: DCPO, batch rate, defect rates, 3PD reliability, fee revenue"

  filters:

  - name: date_range
    title: "Date Range"
    type: date_filter
    default_value: "30 days"
    allow_multiple_values: true
    required: false
    ui_config:
      type: relative_timeframes
      display: inline

  - name: warehouse
    title: "Warehouse"
    type: field_filter
    explore: dispatch_kpis
    field: dispatch_kpis.warehouse_id
    default_value: ""
    allow_multiple_values: true
    required: false
    ui_config:
      type: checkboxes
      display: popover

  # ---------------------------------------------------------------------------
  # ROW 1: Summary KPI tiles
  # ---------------------------------------------------------------------------

  - name: avg_dcpo_tile
    title: "Avg DCPO (30d)"
    model: delivery_ops
    explore: dispatch_kpis
    type: single_value
    fields: [dispatch_kpis.avg_dcpo]
    filters:
      dispatch_kpis.snapshot_date: "30 days"
    value_format: "$#,##0.00"
    comparison_type: change
    show_comparison: true
    comparison_label: "vs prior 30d"
    row: 0
    col: 0
    width: 4
    height: 3

  - name: defect_rate_tile
    title: "Defect Rate (30d)"
    model: delivery_ops
    explore: dispatch_kpis
    type: single_value
    fields: [dispatch_kpis.defect_rate]
    filters:
      dispatch_kpis.snapshot_date: "30 days"
    value_format: "0.00%"
    comparison_type: change
    show_comparison: true
    comparison_label: "vs prior 30d"
    row: 0
    col: 4
    width: 4
    height: 3

  - name: batch_rate_tile
    title: "Batch Rate (30d)"
    model: delivery_ops
    explore: dispatch_kpis
    type: single_value
    fields: [dispatch_kpis.batch_rate]
    filters:
      dispatch_kpis.snapshot_date: "30 days"
    value_format: "0.0%"
    comparison_type: change
    show_comparison: true
    row: 0
    col: 8
    width: 4
    height: 3

  - name: fee_revenue_tile
    title: "Fee Revenue (30d)"
    model: delivery_ops
    explore: dispatch_kpis
    type: single_value
    fields: [dispatch_kpis.total_fee_revenue]
    filters:
      dispatch_kpis.snapshot_date: "30 days"
    value_format: "$#,##0"
    comparison_type: change
    show_comparison: true
    row: 0
    col: 12
    width: 4
    height: 3

  - name: cancellation_rate_tile
    title: "Cancellation Rate (30d)"
    model: delivery_ops
    explore: dispatch_kpis
    type: single_value
    fields: [dispatch_kpis.cancellation_rate]
    filters:
      dispatch_kpis.snapshot_date: "30 days"
    value_format: "0.00%"
    comparison_type: change
    show_comparison: true
    row: 0
    col: 16
    width: 4
    height: 3

  - name: dnr_rate_tile
    title: "DNR Rate (30d)"
    model: delivery_ops
    explore: dispatch_kpis
    type: single_value
    fields: [dispatch_kpis.dnr_rate]
    filters:
      dispatch_kpis.snapshot_date: "30 days"
    value_format: "0.00%"
    comparison_type: change
    show_comparison: true
    row: 0
    col: 20
    width: 4
    height: 3

  # ---------------------------------------------------------------------------
  # ROW 2: DCPO Trend Line
  # ---------------------------------------------------------------------------

  - name: dcpo_trend_chart
    title: "DCPO & Net DCPO Trend by Warehouse"
    model: delivery_ops
    explore: dispatch_kpis
    type: looker_line
    fields: [dispatch_kpis.snapshot_date, dispatch_kpis.warehouse_id, dispatch_kpis.avg_dcpo]
    pivots: [dispatch_kpis.warehouse_id]
    sorts: [dispatch_kpis.snapshot_date asc]
    filters:
      dispatch_kpis.snapshot_date: "30 days"
    x_axis_gridlines: false
    y_axis_gridlines: true
    show_view_names: false
    legend_position: right
    y_axis_combined: true
    reference_lines:
      - reference_type: line
        line_value: "6.50"
        label: "DCPO Target ($6.50)"
        color: "#e8372c"
    row: 3
    col: 0
    width: 14
    height: 8

  # ---------------------------------------------------------------------------
  # ROW 2: Batch Rate by Warehouse (bar)
  # ---------------------------------------------------------------------------

  - name: batch_rate_bar
    title: "Batch Rate by Warehouse (Last 30d)"
    model: delivery_ops
    explore: dispatch_kpis
    type: looker_bar
    fields: [dispatch_kpis.warehouse_id, dispatch_kpis.batch_rate]
    sorts: [dispatch_kpis.batch_rate desc]
    filters:
      dispatch_kpis.snapshot_date: "30 days"
    y_axes:
      - label: "Batch Rate"
        value_format: "0%"
    row: 3
    col: 14
    width: 10
    height: 8

  # ---------------------------------------------------------------------------
  # ROW 3: Defect Rate trend + Partner Reliability table
  # ---------------------------------------------------------------------------

  - name: defect_trend
    title: "Defect Rate Trend: Cancellations vs DNRs"
    model: delivery_ops
    explore: dispatch_kpis
    type: looker_area
    fields:
      [dispatch_kpis.snapshot_date,
       dispatch_kpis.cancellation_rate,
       dispatch_kpis.dnr_rate]
    sorts: [dispatch_kpis.snapshot_date asc]
    filters:
      dispatch_kpis.snapshot_date: "30 days"
    stacking: normal
    colors: ["#e8372c", "#f1aa35"]
    row: 11
    col: 0
    width: 14
    height: 8

  - name: partner_reliability_table
    title: "3PD Partner Reliability (Last 4 Weeks)"
    model: delivery_ops
    explore: partner_reliability
    type: looker_grid
    fields:
      [partner_reliability.week_start,
       partner_reliability.partner_id,
       partner_reliability.warehouse_id,
       partner_reliability.total_dispatched,
       partner_reliability.avg_reliability_rate,
       partner_reliability.avg_cost_per_delivery,
       partner_reliability.true_cost_per_delivery]
    sorts: [partner_reliability.week_start desc]
    filters:
      partner_reliability.week_start: "4 weeks"
    row: 11
    col: 14
    width: 10
    height: 8

  # ---------------------------------------------------------------------------
  # ROW 4: Fee Revenue breakdown
  # ---------------------------------------------------------------------------

  - name: fee_revenue_breakdown
    title: "Fee Revenue: Priority vs Distance (By Warehouse)"
    model: delivery_ops
    explore: fee_revenue
    type: looker_column
    fields:
      [fee_revenue.warehouse_id,
       fee_revenue.total_priority_fee_revenue,
       fee_revenue.total_distance_fee_revenue]
    sorts: [fee_revenue.total_priority_fee_revenue desc]
    filters:
      fee_revenue.report_date: "30 days"
    stacking: normal
    colors: ["#0d6efd", "#6f42c1"]
    row: 19
    col: 0
    width: 12
    height: 7

  - name: fee_attach_rate
    title: "Priority Fee Attach Rate by Warehouse"
    model: delivery_ops
    explore: fee_revenue
    type: looker_bar
    fields: [fee_revenue.warehouse_id, fee_revenue.avg_priority_fee_attach_rate]
    sorts: [fee_revenue.avg_priority_fee_attach_rate desc]
    filters:
      fee_revenue.report_date: "30 days"
    y_axes:
      - label: "Attach Rate"
        value_format: "0%"
    row: 19
    col: 12
    width: 12
    height: 7
