output "pubsub_topic" {
  description = "Primary Pub/Sub topic for raw HubSpot webhook payloads."
  value       = google_pubsub_topic.leads_raw.name
}

output "cloud_run_url" {
  description = "Public HTTPS endpoint for the HubSpot webhook."
  value       = google_cloud_run_service.webhook.status[0].url
}

output "workflow_name" {
  description = "Fully qualified ID of the lead screening workflow."
  value       = google_workflows_workflow.screening.name
}

output "secrets" {
  description = "Secret Manager secret resource names to populate with credentials."
  value       = { for k, secret in google_secret_manager_secret.managed : k => secret.name }
}
