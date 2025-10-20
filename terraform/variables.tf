variable "project_id" {
  description = "Google Cloud project ID hosting all resources."
  type        = string
}

variable "region" {
  description = "Primary region for regional services (Cloud Run, Workflows)."
  type        = string
  default     = "asia-northeast1"
}

variable "location" {
  description = "Multi-region/region for data services such as BigQuery."
  type        = string
  default     = "asia-northeast1"
}

variable "hubspot_webhook_image" {
  description = "Container image URI for the HubSpot webhook Cloud Run service."
  type        = string
}

variable "slack_channel_id" {
  description = "Slack channel ID for outbound notifications."
  type        = string
}

variable "enable_static_egress" {
  description = "Set to true if downstream APIs require fixed outbound IPs."
  type        = bool
  default     = false
}
