# Legal Ops Screening Runbook

## Purpose

This runbook covers day-two operations for the HubSpot → Slack → AI screening flow. It assumes deployment through Terraform under the `legalops-screening` label.

## Alert Sources

- **Cloud Monitoring**: Alerting policies on Pub/Sub backlog, Eventarc trigger failures, Cloud Run errors.
- **Error Reporting**: Cloud Run service exceptions, Workflows step failures.
- **BigQuery**: Data freshness checks on `legal_check.lead_checks`.

## Common Scenarios

### 1. Pub/Sub backlog or DLQ growth
1. Inspect metrics for `leads.raw` subscription (`ack`/`nack` rates).
2. Review `leads.dlq` topic message samples with `gcloud pubsub subscriptions pull`.
3. If payloads are valid, reprocess with `gcloud pubsub subscriptions ack` + manual publish back to `leads.raw`.
4. If payloads are corrupt or signature failures, discard and investigate upstream (HubSpot).

### 2. Cloud Run webhook errors
1. Check Cloud Run logs filtered by `severity>=ERROR`.
2. 4xx responses typically mean signature validation issues—confirm app secret alignment in Secret Manager.
3. 5xx responses during Pub/Sub publish usually indicate IAM/regional service disruptions; verify service account `roles/pubsub.publisher`.

### 3. Workflows execution failures
1. Use `gcloud workflows executions describe` on failed execution ID.
2. Identify failing step; common causes:
   - `dlp_mask`: DLP quota exhausted → throttle or raise quotas.
   - `openai_request`: OpenAI network/429 → implement retry window (future improvement).
   - `write_bigquery`: Schema mismatch → confirm table definition matches payload.
3. Re-run with `gcloud workflows executions run` after remediation, supplying the original Pub/Sub payload.

### 4. Slack delivery issues
1. Confirm Slack API responses (`ok=false`). Errors surface in Workflows logs.
2. Validate bot token secret (`slack_bot_token`) and channel membership.
3. For reaction failures, ensure bot has permission to add emoji in target channel.

### 5. Regulatory watchlist matches (future extension)
1. When `sanctions_match=true`, Slack thread message will call out the watchlist hit.
2. Escalate to compliance team per policy; do not proceed without human clearance.

## Secret Rotation

1. Rotate credential in source system.
2. Add new Secret Manager version:
   ```
   gcloud secrets versions add <secret-id> --data-file=<(printf '%s' "$VALUE")
   ```
3. No redeploy needed; Cloud Run and Workflows fetch `latest` on next invocation.

## Disaster Recovery

- **Infrastructure drift**: Re-run `terraform apply`.
- **BigQuery data export**: Use `EXPORT DATA` to Cloud Storage for backup.
- **Rollback**: Utilize artifact registry image history for Cloud Run; `gcloud run deploy` with previous tag.

## Change Management

- All changes via PR + CI.
- Apply Terraform with audited service account.
- Record model version changes in BigQuery `model_name` field.

## Useful Commands

```
# Tail Cloud Run logs
gcloud run services logs read hubspot-webhook --region=${REGION}

# Trigger workflow manually with local event fixture
gcloud workflows executions run lead-screening \
  --data="$(cat sample-events/hubspot-deal.json)" \
  --location=${REGION}
```
