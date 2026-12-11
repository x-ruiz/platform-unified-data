# Spec 07: per-env CI identity for lakehouse DDL (namespaces now, tables later).
# Least privilege: BigLake Editor + quota-project use only; impersonated keylessly from this
# repository's main ref only (same repository_ref principal shape as the org apply SA).

locals {
  lakehouse_ddl_roles = toset([
    "roles/biglake.editor",
    "roles/serviceusage.serviceUsageConsumer",
  ])
}

resource "google_service_account" "lakehouse_ddl" {
  project      = module.project.project_id
  account_id   = "sa-lakehouse-ddl"
  display_name = "Lakehouse DDL (namespaces and tables)"
  description  = "Runs sdk-lakehouse DDL against the bronze catalog from GitHub Actions on main (Spec 07)."

  depends_on = [module.project, google_project_service.platform_apis]
}

resource "google_project_iam_member" "lakehouse_ddl" {
  for_each = local.lakehouse_ddl_roles

  project = module.project.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.lakehouse_ddl.email}"
}

resource "google_service_account_iam_member" "lakehouse_ddl_wif" {
  service_account_id = google_service_account.lakehouse_ddl.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${var.wif_pool_name}/attribute.repository_ref/${var.github_repository}:refs/heads/main"
}
