# Repository Guidelines

## Project Structure & Module Organization
`services/hubspot-webhook` contains the TypeScript Cloud Run service that ingests HubSpot webhooks and publishes to Pub/Sub. Infrastructure-as-code lives in `terraform/` with core modules plus the BigQuery schema under `terraform/schemas/`. Workflow logic for orchestration sits in `workflows/lead_screening.yaml`. Operational notes are consolidated in `ops/runbook.md`, and `sample-events/` hosts fixtures such as `hubspot-deal.json` for manual executions.

## Build, Test, and Development Commands
From `services/hubspot-webhook/`, run `npm install` once, then `npm run dev` for a hot-reload local server and `npm run build` to emit `dist/` for deployment. `npm run lint` enforces the TypeScript ESLint ruleset. Provisioning pipelines use Terraform 1.5+: execute `terraform init`, `terraform plan`, and `terraform apply` inside `terraform/`. Workflow dry runs can be triggered via `gcloud workflows executions run lead-screening --data="$(cat sample-events/hubspot-deal.json)"`.

## Coding Style & Naming Conventions
The webhook service targets Node 20 in strict TypeScript with ES module syntax. Prefer explicit types, top-level async handlers, and dependency injection for external clients. Use camelCase for variables and functions, PascalCase for types, and keep filenames kebab-case (for example, `lead-screening.yaml`). ESLint with the Prettier config (see `package.json`) governs formatting; run the linter before committing. Maintain lightweight inline logging via `pino` and avoid console statements.

## Testing Guidelines
Automated tests are not yet committed; new suites should use Vitest or Jest colocated under `services/hubspot-webhook/src/__tests__/`. Mirror webhook signature scenarios using buffers to validate timestamp skew and signing logic. For integration checks, rely on `sample-events/` payloads and ensure Pub/Sub publishing is stubbed. Aim for meaningful coverage on signature verification, error handling, and Pub/Sub publishing retries; document assumptions in test names following `should_<expected_behavior>` phrasing.

## Commit & Pull Request Guidelines
Existing history favors concise, sentence-style commits (“Initial legal ops screening stack”). Follow the conventional imperative mood (e.g., “Add Pub/Sub retry wrapper”) and scope prefixes when helpful (`terraform:`, `webhook:`). Every pull request should include: a summary of behavior change, deployment or Terraform considerations, links to related HubSpot or Jira tickets, test evidence (`npm run lint`, manual curl output), and screenshots for Slack-facing adjustments. Flag any required secrets or config updates explicitly.

## Security & Configuration Notes
Guard production secrets: never commit `.tfvars`, API keys, or Slack tokens—load them through Google Secret Manager as described in the README. Grant least-privilege IAM roles to the Cloud Run and Workflows service accounts before applying Terraform. When developing locally, export `HUBSPOT_APP_SECRET`, `PUBSUB_TOPIC`, and `LOG_LEVEL` with non-production values and avoid persisting them in shell history.
