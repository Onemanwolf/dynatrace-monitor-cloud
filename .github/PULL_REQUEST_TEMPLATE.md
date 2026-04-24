## Scope

<!-- What does this PR change? Link to issue or ticket. -->

## Validation checklist

- [ ] `az bicep build` passes for all modified templates
- [ ] `az bicep lint` passes against `bicepconfig.json` (waivers justified inline if any)
- [ ] `az deployment group what-if` output reviewed — diffs pasted below or linked to workflow run
- [ ] `.bicepparam` env files updated consistently (dev / nonprod / prod) where values changed
- [ ] README updated if repo layout, deployment order, inputs, or CI/CD behavior changed

## Environment(s) affected

- [ ] dev
- [ ] nonprod
- [ ] prod
- [ ] N/A — repo hygiene or documentation only

## Risk & rollback

<!--
- What could go wrong at deployment time?
- Is this change idempotent? Require manual steps, data migration, or downtime?
- How do we roll back? (redeploy previous commit / uninstall extension / revert revision of extension)
-->

## What-if output (if applicable)

<details>
<summary>Paste or link to `az deployment group what-if` output</summary>

```
```

</details>
