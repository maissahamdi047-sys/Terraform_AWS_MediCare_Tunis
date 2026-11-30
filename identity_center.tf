# =====================================================================
# IAM Identity Center (SSO) : permission sets + groupes. Necessite AWS Organizations,
# absent du Learner Lab -> enable_identity_center = false par defaut.
# La MFA se configure dans la console (Identity Center > Settings > Authentication >
# Multi-factor authentication : "Every time they sign in") : pas pilotable par Terraform.
# Les utilisateurs sont ajoutes a ces groupes par l'administrateur.
# =====================================================================
data "aws_ssoadmin_instances" "this" {
  count = var.enable_identity_center ? 1 : 0
}

locals {
  sso_on           = var.enable_identity_center
  sso_instance_arn = local.sso_on ? tolist(data.aws_ssoadmin_instances.this[0].arns)[0] : null
  sso_store_id     = local.sso_on ? tolist(data.aws_ssoadmin_instances.this[0].identity_store_ids)[0] : null

  sso_sets = {
    CloudAdmin        = { has_inline = true, description = "Administration (garde-fous anti-effacement des preuves)", managed = "arn:aws:iam::aws:policy/PowerUserAccess", inline = data.aws_iam_policy_document.admin_guardrails.json }
    SocAuditor        = { has_inline = false, description = "Lecture seule securite", managed = "arn:aws:iam::aws:policy/SecurityAudit", inline = null }
    IncidentResponder = { has_inline = true, description = "Confinement et preuves", managed = null, inline = data.aws_iam_policy_document.responder.json }
    DataOperator      = { has_inline = true, description = "Acces aux donnees du bucket applicatif", managed = null, inline = data.aws_iam_policy_document.data_operator.json }
  }
}

resource "aws_ssoadmin_permission_set" "this" {
  for_each         = { for k, v in local.sso_sets : k => v if local.sso_on }
  name             = each.key
  description      = each.value.description
  instance_arn     = local.sso_instance_arn
  session_duration = "PT1H"
}

resource "aws_ssoadmin_managed_policy_attachment" "this" {
  for_each           = { for k, v in local.sso_sets : k => v if local.sso_on && v.managed != null }
  instance_arn       = local.sso_instance_arn
  managed_policy_arn = each.value.managed
  permission_set_arn = aws_ssoadmin_permission_set.this[each.key].arn
}

resource "aws_ssoadmin_permission_set_inline_policy" "this" {
  for_each           = { for k, v in local.sso_sets : k => v if local.sso_on && v.has_inline }
  inline_policy      = each.value.inline
  instance_arn       = local.sso_instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.this[each.key].arn
}

resource "aws_identitystore_group" "this" {
  for_each          = { for k, v in local.sso_sets : k => v if local.sso_on }
  identity_store_id = local.sso_store_id
  display_name      = "${local.name}-${each.key}"
  description       = each.value.description
}

resource "aws_ssoadmin_account_assignment" "this" {
  for_each           = { for k, v in local.sso_sets : k => v if local.sso_on }
  instance_arn       = local.sso_instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.this[each.key].arn
  principal_id       = aws_identitystore_group.this[each.key].group_id
  principal_type     = "GROUP"
  target_id          = local.account_id
  target_type        = "AWS_ACCOUNT"
}
