# SECOTRON/.github

Organisation-wide defaults and shared plumbing for [SECOTRON](https://www.secotron.eu) repositories:

- **Default community health files**: [`SECURITY.md`](SECURITY.md) and
  [`FUNDING.yml`](.github/FUNDING.yml) apply to every SECOTRON repo that has none of its own.
- **Release code signing**: one Azure Artifact Signing account (formerly *Trusted Signing*) that
  any enrolled SECOTRON repo can use to Authenticode-sign its Windows releases, through the
  reusable workflow [`sign-windows.yml`](.github/workflows/sign-windows.yml).

## Code signing

```mermaid
flowchart LR
  subgraph repo["Product repo (e.g. azure-key-vault-key-storage-provider)"]
    build["build job<br/>uploads unsigned files"] --> sign
    sign["sign job<br/>uses SECOTRON/.github sign-windows.yml<br/>environment: release-signing (main, v* only)"] --> publish["publish job<br/>uses signed files"]
  end
  sign -- "GitHub OIDC token<br/>sub = repo:SECOTRON@id/REPO@id:environment:release-signing" --> entra["Entra app<br/>secotron-code-signing-github<br/>(federated credential per repo, no secrets)"]
  entra -- "Certificate Profile Signer<br/>(one profile only)" --> acct["Artifact Signing account<br/>secotron-signing (West Europe, Basic)<br/>profile secotron-public (PublicTrust)"]
  acct -- "short-lived cert, RFC 3161 timestamp" --> sign
```

| Piece | Where |
| --- | --- |
| Resource group, Artifact Signing account (Basic, West Europe), delete lock, Identity Verifier role, Entra app + service principal, federated credentials, Signer role | [`infra/code-signing`](infra/code-signing) (OpenTofu) |
| OpenTofu state | `stsecotrontfstate` / `tfstate` / `secotron/code-signing.tfstate` in `rg-secotron-tfstate`, Entra auth only ([`scripts/bootstrap-state.sh`](scripts/bootstrap-state.sh)) |
| Enrolled repos | [`infra/code-signing/enrolled-repos.auto.tfvars.json`](infra/code-signing/enrolled-repos.auto.tfvars.json) |
| Certificate profile | created by [`scripts/finish-setup.sh`](scripts/finish-setup.sh) after identity validation |

Security properties: no secrets anywhere (OIDC only); a repo can only sign from jobs in its
`release-signing` environment, which accepts deployments from `main` and `v*` tags only; the
identity holds the Signer role on one certificate profile and nothing else; certificates are
issued per signing operation by Microsoft and every signature is RFC 3161 timestamped, so
signatures stay valid after the short-lived certificate expires.

Cost: Basic SKU, USD 9.99 / EUR 9.11 per month (Azure Retail Prices API, December 2026) including
5,000 signatures; overage USD 0.005 per signature. Billing runs from account creation, whether
or not anything is signed. The state storage account costs cents.

### One-time setup (done)

```sh
az login && az account set -s "<subscription>"
scripts/bootstrap-state.sh                         # state store
export ARM_SUBSCRIPTION_ID=$(az account show --query id -o tsv)
tofu -chdir=infra/code-signing init && tofu -chdir=infra/code-signing apply
```

### Identity validation (owner, Azure portal only)

Public Trust needs a validated legal entity. This cannot be scripted. The person doing it needs
the *Artifact Signing Identity Verifier* role on the account (OpenTofu grants it to whoever runs
`apply`; set `identity_verifiers` to change that).

1. Azure portal → **Artifact Signing Accounts** → `secotron-signing` → **Objects → Identity
   validations**.
2. Select **Organization** → **New identity** → **Public**.
3. Fill in, exactly as in the company register:
   - **Organization name**: the legal entity name (it becomes the certificate's O and CN).
   - **Website url**: `https://www.secotron.eu` (a domain the entity owns).
   - **Primary email**: a personal, monitored mailbox on that domain (not a shared mailbox),
     able to receive external mail with links; links expire after 7 days.
   - **Secondary email**: a different address on the same domain (a distribution list is fine).
   - **Business identifier**: the enterprise number (KBO/BCE or VAT number).
   - **Street, city, country, state/province, postal code**: registered business address.
   - **First / last name**: the representative, exactly as on their government ID.
   - Leave **Seller ID** empty (Microsoft Store only).
4. Check **Certificate subject preview**, then **Create**. Status becomes *In Progress*.
5. When it turns *Action Required*, open the request (or the email to the primary address) and
   complete the representative's individual verification: AU10TIX ID check on a phone, then add
   the Verified ID to Microsoft Authenticator and share it.
6. If more documents are requested, upload them in the portal (three attempts). Have ready, each
   issued in the last 12 months and valid for at least two more: company register extract /
   articles listing the exact name and address, and the domain registration or renewal invoice
   naming the entity.
7. Wait for *Completed* (Microsoft quotes 1 to 30 business days). Copy the **Identity validation
   Id** from the validation's detail pane.
8. Run:

   ```sh
   GH_TOKEN=$(gh auth token) scripts/finish-setup.sh <identity-validation-id>   # profile secotron-public
   ```

   It creates the PublicTrust profile, grants the Signer role and sets
   `ARTIFACT_SIGNING_PROFILE` in every enrolled repo. Commit `profile.auto.tfvars.json` via a PR.

### Enroll a repository

```sh
export ARM_SUBSCRIPTION_ID=$(az account show --query id -o tsv)
GH_TOKEN=$(gh auth token) scripts/enroll-repo.sh SECOTRON/<repo>
```

This adds the repo to `enrolled-repos.auto.tfvars.json`, creates its federated credential, creates
the `release-signing` environment (deployments from `main` and `v*` tags only) and sets the
environment variables `AZURE_SIGNING_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`,
`ARTIFACT_SIGNING_ENDPOINT`, `ARTIFACT_SIGNING_ACCOUNT`, `ARTIFACT_SIGNING_PROFILE`. Commit the
tfvars change via a PR. One Entra app holds at most 20 federated credentials.

The OIDC subject uses the repo's own prefix (`gh api repos/OWNER/REPO/actions/oidc/customization/sub`),
so repos with GitHub's immutable subject format (`repo:SECOTRON@84264775/NAME@ID`) keep working
after a rename. If a repo changes its subject customisation, enroll it again.

### Use it in a release workflow

```yaml
jobs:
  build:
    # ... build, then:
    #   - uses: actions/upload-artifact@<sha>
    #     with: { name: unsigned, path: dist/ }

  sign:
    needs: build
    permissions:
      id-token: write
      contents: read
    uses: SECOTRON/.github/.github/workflows/sign-windows.yml@<full commit sha> # main
    with:
      artifact-name: unsigned
      signed-artifact-name: signed
      files-filter: exe,dll,msi
      description: SECOTRON Product Name
      description-url: https://www.secotron.eu

  publish:
    needs: sign
    # - uses: actions/download-artifact@<sha>
    #   with: { name: signed, path: dist/ }
```

Notes:

- The calling job cannot set `environment`; the reusable job runs in the caller repo's
  `release-signing` environment and reads its variables from there. GitHub puts the **caller**
  repo and that environment in the OIDC subject, which is what the federated credential matches.
- Pin the workflow to a full commit SHA; Dependabot keeps it current.
- Sign binaries **before** they go into an installer, then sign the installer itself: call the
  workflow twice (exe/dll, then msi) with a packaging job in between.
- Inputs: `artifact-name`, `signed-artifact-name` (required), `files-filter` (default
  `exe,dll,msi`; extensions or wildcards), `recurse` (true), `description`, `description-url`,
  `retention-days` (7), `environment` (`release-signing`), and optional overrides for every
  environment variable above.
- Every matched file must report `Get-AuthenticodeSignature` status `Valid` with a timestamp, or
  the job fails. The step summary lists each file and signer.

### Changes and removal

- `tofu -chdir=infra/code-signing plan` must be clean after any merge to `main`.
- Unenroll: remove the repo from `enrolled-repos.auto.tfvars.json`, `tofu apply`, delete the
  environment in that repo.
- The account has a `CanNotDelete` lock: deleting it deletes all certificate profiles and stops
  signing. Remove the lock deliberately if that is really intended.

## Licence

[Apache-2.0](LICENSE).
