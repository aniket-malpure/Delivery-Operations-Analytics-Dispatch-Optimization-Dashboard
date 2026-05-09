# delivery_ops.model.lkml
# ========================
# Looker LookML Model — Delivery Operations Analytics
# Covers: Dispatch, Defects, 3PD Partners, Fee Revenue, A/B Experiments
#
# This model connects to the PostgreSQL / Redshift delivery_ops database.
# All views reference the SQL views and tables defined in sql/01-06_*.sql

connection: "delivery_ops_db"

# Include all explore and view files in this model
include: "/views/**/*.view.lkml"
include: "/explores/**/*.explore.lkml"
include: "/dashboards/**/*.dashboard.lookml"

# ---------------------------------------------------------------------------
# Model-level fiscal calendar settings
# ---------------------------------------------------------------------------
fiscal_month_offset: 0   # calendar year = fiscal year

# ---------------------------------------------------------------------------
# Label overrides for business-friendly naming
# ---------------------------------------------------------------------------
label: "Delivery Operations"

# ---------------------------------------------------------------------------
# Access grants (restrict sensitive cost data to ops leadership)
# ---------------------------------------------------------------------------
access_grant: ops_leadership {
  user_attribute: team
  allowed_values: [ "ops_leadership", "finance", "analytics" ]
}

access_grant: all_ops {
  user_attribute: team
  allowed_values: [ "ops_leadership", "finance", "analytics", "ops_analyst", "cs" ]
}
