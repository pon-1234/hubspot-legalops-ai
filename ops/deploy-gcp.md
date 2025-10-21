# GCP Deployment Playbook

## 1. Prerequisites
- Install `gcloud` (>= 456.0.0), `terraform` (>= 1.5.7), and Docker/Cloud Build support.
- Authenticate with the target project:
  ```bash
  gcloud auth login
  gcloud auth application-default login
  gcloud config set project <PROJECT_ID>
  ```
- Ensure Artifact Registry repository (example name `legalops-services`) exists:
  ```bash
  gcloud artifacts repositories create legalops-services \
    --repository-format=docker \
    --location=asia-northeast1
  ```
  Adjust the region if deploying elsewhere.

## 2. Build and Publish the Webhook Image
From `services/hubspot-webhook`:
```bash
npm install
npm run build
export REGION=asia-northeast1
export REPO=legalops-services
export IMAGE_TAG=$(git rev-parse --short HEAD)
gcloud builds submit \
  --tag ${REGION}-docker.pkg.dev/${PROJECT_ID}/${REPO}/hubspot-webhook:${IMAGE_TAG}
```
Note the resulting image URI; reference it in Terraform.

## 3. Configure Terraform Variables
Create `terraform/terraform.tfvars`:
```hcl
project_id           = "<PROJECT_ID>"
region               = "asia-northeast1"
location             = "asia-northeast1"
hubspot_webhook_image = "asia-northeast1-docker.pkg.dev/<PROJECT_ID>/<REPO>/hubspot-webhook:<TAG>"
slack_channel_id     = "CXXXXXXXX"
```
Set `enable_static_egress = true` only if you plan to attach a VPC connector later.

## 4. Apply Infrastructure
```bash
cd terraform
terraform init
terraform plan
terraform apply
```
Confirm the Cloud Run URL and Pub/Sub topic in the outputs. All required APIs are enabled automatically via Terraform.

## 5. Populate Secret Manager
Upload credentials before sending traffic:
```bash
gcloud secrets versions add openai_api_key --data-file=<(printf '%s' "$OPENAI_API_KEY")
gcloud secrets versions add hubspot_app_secret --data-file=<(printf '%s' "$HUBSPOT_APP_SECRET")
gcloud secrets versions add hubspot_private_token --data-file=<(printf '%s' "$HUBSPOT_PRIVATE_TOKEN")
gcloud secrets versions add slack_bot_token --data-file=<(printf '%s' "$SLACK_BOT_TOKEN")
# Optional integrations
gcloud secrets versions add tavily_api_key --data-file=<(printf '%s' "$TAVILY_API_KEY")
gcloud secrets versions add opensanctions_token --data-file=<(printf '%s' "$OPENSANCTIONS_TOKEN")
gcloud secrets versions add csl_api_key --data-file=<(printf '%s' "$CSL_API_KEY")
```

## 6. Post-Deployment Verification
- Hit the Cloud Run health check: `curl https://<WEBHOOK_URL>/healthz`.
- Trigger the workflow manually:
  ```bash
  gcloud workflows executions run lead-screening \
    --location=${REGION} \
    --data="$(cat ../sample-events/hubspot-deal.json)"
  ```
- Confirm Pub/Sub `leads.raw` receives messages and `lead_checks` BigQuery table contains new rows.
- Configure HubSpot webhook to POST to the Cloud Run URL (`/webhook/hubspot`) with signature v3 enabled.
- Ensure Slack app is in the target channel and that required scopes (`chat:write`, `reactions:write`) are granted.

## 7. Next Steps
- Wire CI/CD (Cloud Build or GitHub Actions) to lint (`npm run lint`), run tests, and execute Terraform plans.
- Add alerting policies for Cloud Run errors, Pub/Sub backlog, and Workflows failures as described in `ops/runbook.md`.
