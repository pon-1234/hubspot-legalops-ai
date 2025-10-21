terraform {
  required_version = ">= 1.5.7"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.30"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = "~> 5.30"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

provider "google-beta" {
  project = var.project_id
  region  = var.region
}

locals {
  services = [
    "run.googleapis.com",
    "workflows.googleapis.com",
    "pubsub.googleapis.com",
    "eventarc.googleapis.com",
    "secretmanager.googleapis.com",
    "bigquery.googleapis.com",
    "bigquerystorage.googleapis.com",
    "dlp.googleapis.com",
    "logging.googleapis.com",
    "cloudbuild.googleapis.com"
  ]

  secret_ids = {
    openai_api_key      = "openai_api_key"
    hubspot_app_secret  = "hubspot_app_secret"
    hubspot_token       = "hubspot_private_token"
    slack_bot_token     = "slack_bot_token"
    tavily_api_key      = "tavily_api_key"
    opensanctions_token = "opensanctions_token"
    csl_api_key         = "csl_api_key"
  }
}

resource "google_project_service" "enabled" {
  for_each           = toset(local.services)
  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

# Pub/Sub Topics and Subscription (with DLQ)
resource "google_pubsub_topic" "leads_raw" {
  name    = "leads.raw"
  project = var.project_id
}

resource "google_pubsub_topic" "leads_dlq" {
  name    = "leads.dlq"
  project = var.project_id
}

resource "google_pubsub_subscription" "leads_raw_subscription" {
  name  = "leads.raw.sub"
  topic = google_pubsub_topic.leads_raw.name

  ack_deadline_seconds = 30

  dead_letter_policy {
    dead_letter_topic     = google_pubsub_topic.leads_dlq.id
    max_delivery_attempts = 5
  }

  retry_policy {
    minimum_backoff = "10s"
    maximum_backoff = "600s"
  }

  depends_on = [google_project_service.enabled]
}

# BigQuery Dataset and Table
resource "google_bigquery_dataset" "legal_check" {
  dataset_id = "legal_check"
  project    = var.project_id
  location   = var.location

  labels = {
    application = "legalops-screening"
  }
}

resource "google_bigquery_table" "lead_checks" {
  dataset_id = google_bigquery_dataset.legal_check.dataset_id
  table_id   = "lead_checks"
  project    = var.project_id

  schema              = file("${path.module}/schemas/lead_checks.json")
  deletion_protection = false

  time_partitioning {
    type  = "DAY"
    field = "received_at"
  }

  labels = {
    application = "legalops-screening"
  }
}

# Secret Manager Secrets (versions created out of band)
resource "google_secret_manager_secret" "managed" {
  for_each = local.secret_ids

  secret_id = each.value
  project   = var.project_id

  replication {
    auto {}
  }

  labels = {
    application = "legalops-screening"
  }
}

# Service Accounts
resource "google_service_account" "webhook" {
  account_id   = "hubspot-webhook-sa"
  display_name = "HubSpot Webhook Cloud Run SA"
}

resource "google_service_account" "workflow_runtime" {
  account_id   = "workflow-runtime-sa"
  display_name = "Workflow Runtime Service Account"
}

resource "google_service_account" "eventarc_invoker" {
  account_id   = "workflow-trigger-sa"
  display_name = "Eventarc Trigger Service Account"
}

# IAM bindings
resource "google_project_iam_member" "webhook_pubsub_publisher" {
  project = var.project_id
  role    = "roles/pubsub.publisher"
  member  = "serviceAccount:${google_service_account.webhook.email}"
}

resource "google_secret_manager_secret_iam_member" "webhook_secret_accessor" {
  secret_id = google_secret_manager_secret.managed["hubspot_app_secret"].id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.webhook.email}"
}

resource "google_project_iam_member" "workflow_secret_accessor" {
  project = var.project_id
  role    = "roles/secretmanager.secretAccessor"
  member  = "serviceAccount:${google_service_account.workflow_runtime.email}"
}

resource "google_project_iam_member" "workflow_bigquery_editor" {
  project = var.project_id
  role    = "roles/bigquery.dataEditor"
  member  = "serviceAccount:${google_service_account.workflow_runtime.email}"
}

resource "google_project_iam_member" "workflow_dlp_user" {
  project = var.project_id
  role    = "roles/dlp.user"
  member  = "serviceAccount:${google_service_account.workflow_runtime.email}"
}

resource "google_project_iam_member" "workflow_eventarc_invoker" {
  project = var.project_id
  role    = "roles/workflows.invoker"
  member  = "serviceAccount:${google_service_account.eventarc_invoker.email}"
}

resource "google_project_iam_member" "workflow_pubsub_subscriber" {
  project = var.project_id
  role    = "roles/pubsub.subscriber"
  member  = "serviceAccount:${google_service_account.eventarc_invoker.email}"
}

# Cloud Run Service
resource "google_cloud_run_service" "webhook" {
  name     = "hubspot-webhook"
  project  = var.project_id
  location = var.region

  template {
    spec {
      service_account_name = google_service_account.webhook.email

      containers {
        image = var.hubspot_webhook_image

        env {
          name  = "PUBSUB_TOPIC"
          value = google_pubsub_topic.leads_raw.name
        }
        env {
          name = "HUBSPOT_APP_SECRET"
          value_from {
            secret_key_ref {
              name = google_secret_manager_secret.managed["hubspot_app_secret"].secret_id
              key  = "latest"
            }
          }
        }
      }
    }
  }

  traffic {
    percent         = 100
    latest_revision = true
  }

  autogenerate_revision_name = true

  depends_on = [
    google_project_service.enabled,
    google_service_account.webhook
  ]
}

resource "google_cloud_run_service_iam_member" "public_invoker" {
  location = var.region
  project  = var.project_id
  service  = google_cloud_run_service.webhook.name
  role     = "roles/run.invoker"
  member   = "allUsers"
}

# Workflows definition
resource "google_workflows_workflow" "screening" {
  name   = "lead-screening"
  project  = var.project_id
  region = var.region

  description = "HubSpot deal screening workflow (DLP + OpenAI + Slack)."

  source_contents = templatefile(
    "${path.module}/../workflows/lead_screening.yaml",
    {
      slack_channel_id = var.slack_channel_id
    }
  )
  service_account = google_service_account.workflow_runtime.email

  labels = {
    application = "legalops-screening"
  }
}

# Eventarc trigger for Pub/Sub -> Workflows
resource "google_eventarc_trigger" "lead_screening" {
  name     = "lead-screening-trigger"
  project  = var.project_id
  location = var.region

  matching_criteria {
    attribute = "type"
    value     = "google.cloud.pubsub.topic.v1.messagePublished"
  }

  transport {
    pubsub {
      topic = google_pubsub_topic.leads_raw.id
    }
  }

  destination {
    workflow = google_workflows_workflow.screening.id
  }

  service_account = google_service_account.eventarc_invoker.email

  labels = {
    application = "legalops-screening"
  }
}
