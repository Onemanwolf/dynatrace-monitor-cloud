# Security policy

## Reporting a vulnerability

If you believe you've found a security issue in this repository's Bicep templates, deployment scripts, or GitHub Actions workflows, **do not open a public issue**. Report privately via one of:

- GitHub private vulnerability reporting — **Security → Report a vulnerability** (preferred)
- Email — `security@<your-domain>` (replace with your org's security alias)

Include: a clear description, steps to reproduce or proof-of-concept, the commit SHA or file paths involved, and any suggested remediation.

## Response SLA

| Stage | Target |
|---|---|
| Initial acknowledgment | 3 business days |
| Triage + severity assessment | 10 business days |
| Fix + coordinated disclosure | Severity-dependent |

## Scope

**In scope:**

- Insecure Bicep patterns — hardcoded secrets, over-permissive RBAC, missing encryption, public exposure by default
- GitHub Actions supply-chain risks — unpinned actions, overly broad `permissions:`, secret exfiltration in workflows
- Deployment-script flaws that could leak secrets, escalate privilege, or bypass least-privilege intent

**Out of scope (report elsewhere):**

- Vulnerabilities in the Dynatrace platform itself → Dynatrace security team
- Vulnerabilities in Azure services → Microsoft MSRC (https://msrc.microsoft.com)
- Tenant-data exposure — this repo deploys the observability control/data plane; tenant data handling is the responsibility of workload owners

## Supported versions

This repository tracks `main`. Security fixes are applied to `main`; no long-lived release branches are maintained.
