# HubSpot → Slack AI Legal Screening (GCP × OpenAI)

End-to-end implementation blueprint for automating HubSpot deal screening with OpenAI, Google Cloud, and Slack. This repository includes infrastructure-as-code, Cloud Run webhook service, Google Workflows orchestration, operational runbooks, and sample fixtures.

## High-Level Flow

1. **HubSpot** `deal.creation` webhook posts to **Cloud Run** service.
2. Webhook validates **signature v3**, acknowledges within 5 seconds, publishes payload to **Pub/Sub** topic `leads.raw`.
3. **Eventarc** triggers **Google Workflows** execution.
4. Workflow orchestrates:
   - HubSpot API enrichment (deal + associations).
   - **Cloud DLP** masking of PII.
   - Optional **Tavily** search for supporting citations.
   - **OpenAI** Structured Output call returning JSON verdict.
   - **BigQuery** audit log insert (streaming).
   - **Slack** notification + contextual thread / emoji.
   - HubSpot property backfill (`legal_check_*`).
5. Errors surface via Cloud Logging, Error Reporting, Pub/Sub DLQ, and Workflows execution results.

## Repository Layout

```
terraform/               # Core GCP IaC (Pub/Sub, Cloud Run, Workflows, BigQuery, Secrets, Eventarc)
services/hubspot-webhook # Cloud Run webhook (Express + Pub/Sub publisher)
workflows/               # Google Workflows YAML definition
ops/runbook.md           # Day-two operations guidance
sample-events/           # CloudEvent fixture for manual workflow testing
```

## Prerequisites

- Google Cloud project with billing enabled.
- Terraform ≥ 1.5.7.
- gcloud CLI authenticated with Project Owner or equivalent.
- Container registry (Artifact Registry or GCR) for Cloud Run image storage.
- HubSpot Private App (scopes: `crm.objects.deals.read`, `crm.objects.deals.write`, `companies.read`, `contacts.read`).
- Slack App with `chat:write`, `reactions:write`.
- OpenAI API key (GPT-4o family) and optional Tavily/CSL/OpenSanctions keys.

## Provision GCP Resources

1. Review `terraform/variables.tf` and set values via `terraform.tfvars`:
   ```hcl
   project_id          = "your-gcp-project"
   region              = "asia-northeast1"
   location            = "asia-northeast1"
   hubspot_webhook_image = "asia-northeast1-docker.pkg.dev/PROJECT/REPO/hubspot-webhook:latest"
   slack_channel_id    = "CXXXXXXXX"
   ```
2. Initialize and plan:
   ```
   cd terraform
   terraform init
   terraform plan
   ```
3. Apply the plan once reviewed:
   ```
   terraform apply
   ```
4. Populate Secret Manager with credentials:
   ```
   gcloud secrets versions add openai_api_key --data-file=<(printf '%s' "$OPENAI_API_KEY")
   gcloud secrets versions add hubspot_app_secret --data-file=<(printf '%s' "$HUBSPOT_APP_SECRET")
   gcloud secrets versions add hubspot_private_token --data-file=<(printf '%s' "$HUBSPOT_ACCESS_TOKEN")
   gcloud secrets versions add slack_bot_token --data-file=<(printf '%s' "$SLACK_BOT_TOKEN")
   # optional
   gcloud secrets versions add tavily_api_key --data-file=<(printf '%s' "$TAVILY_API_KEY")
   ```

## Build & Deploy Cloud Run Webhook

1. Build image locally or via Cloud Build:
   ```
   cd services/hubspot-webhook
   npm install
   npm run build
   gcloud builds submit --tag asia-northeast1-docker.pkg.dev/PROJECT/REPO/hubspot-webhook:$(git rev-parse --short HEAD)
   ```
2. Update `hubspot_webhook_image` variable (or Terraform var) with the pushed tag.
3. Re-run `terraform apply` to roll out the latest revision.

### Local Testing

```
npm install
npm run dev

# Send signed webhook sample (replace headers accordingly)
curl -X POST http://localhost:8080/webhook/hubspot \
  -H "Content-Type: application/json" \
  -H "X-HubSpot-Signature-v3: <computed>" \
  -H "X-HubSpot-Request-Timestamp: <epoch-seconds>" \
  --data-binary @sample-hubspot-body.json
```

Signature helper logic mirrors `services/hubspot-webhook/src/index.ts`.

## Workflow Execution

- Deployed Workflow name: `lead-screening`.
- Trigger: Eventarc on Pub/Sub `leads.raw`.
- Manual execution:
  ```
  gcloud workflows executions run lead-screening \
    --location=asia-northeast1 \
    --data="$(cat sample-events/hubspot-deal.json)"
  ```
- Secrets are fetched dynamically at runtime via Secret Manager; ensure versions exist before executing.

## BigQuery Audit Table

`terraform/schemas/lead_checks.json` defines the streaming schema. Data retention and partitioning occur on `received_at`. Consider migrating to Storage Write API for heavy throughput workloads.

## Extensibility Hooks

- **Sanctions Screening**: Populate `opensanctions_token` / `csl_api_key` secrets and extend `maybe_search` section with HTTP lookups controlling `sanctions_match`.
- **Moderation Layer**: Add OpenAI `/moderations` step before `call_openai`.
- **Slack Approvals**: Add interactive buttons and inbound Slack handler (additional Cloud Run + Eventarc).
- **Observability**: Integrate Cloud Monitoring dashboards on Pub/Sub, Cloud Run, Workflows metrics.

## Operations

- Refer to `ops/runbook.md` for alert triage, DLQ replays, and secret rotation procedures.
- Enable log-based metrics for signature failures and OpenAI 429s to track data quality regressions.
- Set up BigQuery views for weekly risk summaries (`decision`, `risk_labels`, `confidence`).

## Security Considerations

- Cloud Run service account limited to `roles/pubsub.publisher`.
- Workflow runtime service account scoped to Secret Manager, BigQuery, DLP.
- Secrets stored only in Secret Manager; no plaintext values in Terraform state (use remote state with encryption).
- For static egress requirements, layer Cloud NAT on dedicated VPC and update Cloud Run connector accordingly.

## Next Steps

1. Integrate CI/CD (Cloud Build / GitHub Actions) to lint (`npm run lint`), test, and apply Terraform via service account.
2. Harden retry/backoff strategies in Workflow (wrap OpenAI/Slack steps with `retry:` blocks).
3. Add unit tests/mocks for signature verifier (`services/hubspot-webhook`) using Vitest or Jest.
4. Consider migrating to BigQuery Storage Write API for idempotent ingestion at scale.
