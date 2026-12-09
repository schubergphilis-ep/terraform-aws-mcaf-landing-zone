locals {
  aws_sso_account_assignments = flatten([
    for assignment in var.assignments : [
      for sso_group in assignment.sso_groups : {
        aws_account_id   = assignment.account_id
        aws_account_name = assignment.account_name
        sso_group        = sso_group
      }
    ]
  ])

  sso_groups = toset([for assignment in local.aws_sso_account_assignments : assignment.sso_group])

  existing_group_ids = {
    for group in data.aws_identitystore_groups.default.groups :
    group.display_name => group.group_id if contains(local.sso_groups, group.display_name)
  }

  group_ids = merge(local.existing_group_ids, { for name, group in data.aws_identitystore_group.pending : name => group.group_id })

  instance_arn        = var.create ? aws_ssoadmin_permission_set.default[0].instance_arn : data.aws_ssoadmin_permission_set.default[0].instance_arn
  permission_set_arn  = var.create ? aws_ssoadmin_permission_set.default[0].arn : data.aws_ssoadmin_permission_set.default[0].arn
  permission_set_name = var.create ? aws_ssoadmin_permission_set.default[0].name : data.aws_ssoadmin_permission_set.default[0].name
}

data "aws_ssoadmin_instances" "default" {}

# Existing groups are resolved during the plan. This lookup must not depend on var.module_depends_on: a depends_on on a
# data source defers the read to the apply as soon as any resource behind the module call has a pending change, which
# makes the group IDs unknown and forces replacement of every account assignment.
data "aws_identitystore_groups" "default" {
  identity_store_id = tolist(data.aws_ssoadmin_instances.default.identity_store_ids)[0]
}

# Groups created in the same run (e.g. pushed from an external identity provider) are not in Identity Center at plan
# time. Only their lookup waits for var.module_depends_on.
data "aws_identitystore_group" "pending" {
  for_each = setsubtract(local.sso_groups, keys(local.existing_group_ids))

  identity_store_id = tolist(data.aws_ssoadmin_instances.default.identity_store_ids)[0]

  alternate_identifier {
    unique_attribute {
      attribute_path  = "DisplayName"
      attribute_value = each.value
    }
  }

  depends_on = [
    var.module_depends_on
  ]
}

# No depends_on here either, for the same reason: with create = false an unknown permission set ARN forces replacement
# of every account assignment.
data "aws_ssoadmin_permission_set" "default" {
  count = var.create ? 0 : 1

  instance_arn = tolist(data.aws_ssoadmin_instances.default.arns)[0]
  name         = var.name
}

resource "aws_ssoadmin_permission_set" "default" {
  count = var.create ? 1 : 0

  name             = var.name
  instance_arn     = tolist(data.aws_ssoadmin_instances.default.arns)[0]
  session_duration = var.session_duration

  depends_on = [
    var.module_depends_on
  ]
}

resource "aws_ssoadmin_account_assignment" "default" {
  for_each = {
    for assignment in local.aws_sso_account_assignments :
    "${assignment.sso_group}:${assignment.aws_account_name}" => assignment
  }

  instance_arn       = local.instance_arn
  permission_set_arn = local.permission_set_arn
  principal_id       = local.group_ids[each.value.sso_group]
  principal_type     = "GROUP"
  target_id          = each.value.aws_account_id
  target_type        = "AWS_ACCOUNT"

  depends_on = [
    var.module_depends_on
  ]
}

resource "aws_ssoadmin_permission_set_inline_policy" "default" {
  count = var.inline_policy != null ? 1 : 0

  inline_policy      = var.inline_policy
  instance_arn       = local.instance_arn
  permission_set_arn = local.permission_set_arn

  depends_on = [
    var.module_depends_on
  ]
}

resource "aws_ssoadmin_managed_policy_attachment" "default" {
  for_each = toset(var.managed_policy_arns)

  instance_arn       = local.instance_arn
  managed_policy_arn = each.value
  permission_set_arn = local.permission_set_arn

  depends_on = [
    var.module_depends_on
  ]
}

resource "aws_ssoadmin_customer_managed_policy_attachment" "customer_managed_policy" {
  count = var.customer_managed_policy_attachment != null ? 1 : 0

  instance_arn       = local.instance_arn
  permission_set_arn = local.permission_set_arn

  customer_managed_policy_reference {
    name = var.customer_managed_policy_attachment.name
    path = var.customer_managed_policy_attachment.path
  }

  depends_on = [
    var.module_depends_on
  ]
}

resource "aws_ssoadmin_permissions_boundary_attachment" "aws_managed_policy" {
  count = var.permissions_boundary_aws_managed_policy_arn != null ? 1 : 0

  instance_arn       = local.instance_arn
  permission_set_arn = local.permission_set_arn

  permissions_boundary {
    managed_policy_arn = var.permissions_boundary_aws_managed_policy_arn
  }

  depends_on = [
    var.module_depends_on
  ]
}

resource "aws_ssoadmin_permissions_boundary_attachment" "customer_managed_policy" {
  count = var.permissions_boundary_customer_managed_policy != null ? 1 : 0

  instance_arn       = local.instance_arn
  permission_set_arn = local.permission_set_arn

  permissions_boundary {
    customer_managed_policy_reference {
      name = var.permissions_boundary_customer_managed_policy.name
      path = var.permissions_boundary_customer_managed_policy.path
    }
  }

  depends_on = [
    var.module_depends_on
  ]
}
