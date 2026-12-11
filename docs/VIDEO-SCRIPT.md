# Demo video script (max 10 minutes)

Format: **[ON SCREEN]** = what you do/show, **SAY** = what you read aloud (adapt in your own words).
Target length ≈ 9:30. Speak slowly; use a cursor highlighter if you can.

## Before you hit record (checklist)

- [ ] Environment is deployed and working. **Warm up the API** 1 minute before recording (open the app, load hives) because it scales to zero and the first call is slow.
- [ ] Browser tabs, in this order:
  1. README on GitHub (architecture diagram visible)
  2. The deployed web app (signed OUT: sign out first)
  3. GA4 → Reports → Realtime
  4. AWS S3 bucket `apiary-photos-…` (Objects tab) and CloudWatch log group `/aws/lambda/apiary-photo-processor`
  5. Azure portal → Cosmos DB → Data Explorer
  6. VS Code with the repo open
  7. GitHub → Pull requests (an open PR `demo-change`, its `ci` run already green) and Actions (a finished `deploy` run)
  8. Azure portal → Key Vault `kv-apiary-…` and Container App → Secrets
  9. AWS Secrets Manager `apiary/webhook-secret`
  10. Azure Cost analysis, AWS Cost Explorer, both Budgets pages
- [ ] Give yourself *Key Vault Secrets User* on the vault (portal → Key Vault → Access control (IAM)) so you can list secrets. This is a demo-only manual step.
- [ ] A small JPG (< 5 MB) and a text file renamed `fake.png` ready on the desktop.
- [ ] **Never reveal secret values.** Show names only. Close anything with personal data (e-mail, student number).

---

## 0:00 – 1:00 · Idea and architecture

**[ON SCREEN]** README on GitHub, scroll to the title, then the Mermaid diagram.

**SAY:**
"Hi, this is Apiary Log, a private inspection journal for beekeepers. You register your hives, log every inspection — brood frames, temperament, whether you saw the queen — and attach photos.

The goal of the project is the cloud architecture, so let me walk through the diagram. The front end is on Azure Static Web Apps. It signs users in with Microsoft Entra ID. The API runs on Azure Container Apps and scales to zero. It validates the Entra token and stores data in Cosmos DB, using a managed identity, so there are no database keys.

Photos go to a private S3 bucket on AWS. When a photo is uploaded, S3 fires a Lambda function, which validates the image and reports back to the Azure API. So both clouds really talk to each other: Azure calls AWS using identity federation, and AWS calls Azure with a signed webhook. There are no long-lived cloud keys anywhere. Secrets live in Key Vault and Secrets Manager."

**[ON SCREEN]** Point at the table "which component runs on which cloud and why" briefly.

---

## 1:00 – 5:00 · The running app

### 1:00 – 2:00 Entra sign-in

**[ON SCREEN]** Switch to the web app (signed out). Click **Sign in with Microsoft**.

**SAY:** "Authentication is Microsoft Entra ID. The browser uses MSAL and gets an access token for our own API scope, `access_as_user`."

**[ON SCREEN]** Complete login (and the MFA prompt). Back in the app, your name appears top right.
Press **F12 → Network**, click any `/api/hives` request, show the `Authorization: Bearer …` header (do **not** zoom into the token text; just the header name).

**SAY:** "Every API call carries this bearer token, and the backend validates signature, issuer, audience and scope. Without it, the API returns 401."

*(Optional 10 s: in the Console run `fetch(APP_CONFIG.apiUrl + '/api/hives').then(r => r.status)` → shows `401`.)*

### 2:00 – 3:00 Feature using the database

**[ON SCREEN]** Add a hive "Hive 1 / Orchard". Select it. Fill an inspection: today, 6 brood frames, temperament 4, tick *Queen seen*, note "Strong colony, new frames added". Save (no photo yet).

**SAY:** "Hives and inspections are stored in Azure Cosmos DB, partitioned by the user's object ID, so users only see their own data."

**[ON SCREEN]** Switch to the Azure portal → Cosmos DB → Data Explorer → `apiary` → `inspections` → Items. Open the new document.

**SAY:** "Here's the document. This account has local key authentication disabled — the API reaches it only through its managed identity."

### 3:00 – 4:30 Upload that triggers the function

**[ON SCREEN]** Back in the app: add another inspection **with the JPG**. Save.

**SAY:** "The browser asks the API for a pre-signed URL, then uploads the photo straight to the private S3 bucket on AWS. The API got its AWS access by exchanging its Azure managed-identity token with AWS STS — no access keys."

**[ON SCREEN]** The photo shows "processing…" then the thumbnail appears.

**SAY:** "The upload triggered an S3 event, which invoked our Lambda function."

**[ON SCREEN]** Switch to AWS S3 bucket → `uploads/` → show the object and that "Block all public access" is on. Then CloudWatch → latest log stream of the Lambda; point at the line `reported uploads/…`.

**SAY:** "The Lambda checked that it's a real JPEG or PNG, computed a hash and dimensions, and called back the Azure API with an HMAC-signed request. The API then marked the photo as ready."

**[ON SCREEN]** Back in the app, hover the photo to show the size tooltip. Then upload `fake.png` (text file renamed) in a new inspection.

**SAY:** "If I upload something that isn't really an image, the Lambda rejects and deletes it."

**[ON SCREEN]** Photo shows "rejected: not a JPEG or PNG image".

### 4:30 – 5:00 Google Analytics

**[ON SCREEN]** GA4 → Realtime. Point at the events card: `upload_photo`, `create_hive`, `log_inspection`, `login`. (Do one more upload now if the list is empty.)

**SAY:** "Google Analytics 4 receives custom events from the front end — for example `upload_photo`, sent through `gtag('event', …)`."

**[ON SCREEN]** Quick cut to `web/app.js`, search for `track('upload_photo'` (one second).

---

## 5:00 – 9:00 · Terraform, pipeline, secrets

### 5:00 – 6:30 Terraform

**[ON SCREEN]** VS Code, Explorer showing `infra/azure` and `infra/aws`.

**SAY:** "All runtime cloud resources on both providers are created with Terraform, one stack per cloud, with remote state: an Azure Storage container for Azure, and an S3 bucket with native locking for AWS."

**[ON SCREEN]** Open `infra/azure/main.tf`; scroll quickly through: Static Web App, Key Vault, Cosmos (`free_tier_enabled`, `local_authentication_enabled = false`), Container App (`min_replicas = 0`, the `secret` block with `key_vault_secret_id`).

**SAY:** "Note the container app secret is a Key Vault reference resolved by the managed identity — the value never appears in app settings."

**[ON SCREEN]** Open `infra/aws/main.tf`; show the S3 bucket + public access block, the `aws_s3_bucket_notification`, the Lambda, and the `aws_iam_openid_connect_provider` + role trust conditions.

**SAY:** "The AWS stack reads the Azure stack's outputs through remote state, and creates the OIDC provider that lets the API's Azure identity assume a role limited to this bucket."

**[ON SCREEN]** Open README → "Manually created resources" table.

**SAY:** "Only a few things are created by hand, and they are listed and justified in the README: budgets, the state storage, the GitHub identities Terraform itself needs, and the Entra app registrations, because registering them from CI needs a Graph permission only a tenant admin can grant."

### 6:30 – 8:00 Pipeline

**[ON SCREEN]** GitHub → Pull requests → open `demo-change` → Checks. Open the `ci` run → job summary showing **Azure plan** and **AWS plan**.

**SAY:** "On every pull request the pipeline runs unit tests, terraform fmt and validate, and a terraform plan for both clouds. It authenticates with GitHub OIDC — there are no stored credentials; the repository only has variables, no secrets."

**[ON SCREEN]** Show `.github/workflows/ci.yml` briefly (the `azure/login` and `configure-aws-credentials` steps). Then click **Merge pull request → Confirm**.

**[ON SCREEN]** Actions → the new `deploy` run starts. Show the job graph: test → image → azure → aws → web.

**SAY:** "On merge to main, it tests, builds and pushes the API image, applies the Azure stack, then the AWS stack, and finally publishes the front end. This takes about ten minutes, so I'll jump to a previous completed run."

**[ON SCREEN]** (Cut) Open an older, finished green `deploy` run; show all jobs green and the final `web` job.

### 8:00 – 9:00 Secrets in the vault

**[ON SCREEN]** Azure portal → Key Vault → Secrets: show `webhook-secret` (name only, don't click *Show secret value*).

**SAY:** "The only secret in the system, the webhook signing key, is generated by Terraform and stored in Key Vault."

**[ON SCREEN]** Container App → Settings → Secrets: show the entry `webhook-secret` with *Key Vault reference* type. Then Environment variables: `WEBHOOK_SECRET` shown as "reference a secret".

**[ON SCREEN]** AWS Secrets Manager → `apiary/webhook-secret` (no value). Lambda → Configuration → Environment variables: only the secret's ARN.

**SAY:** "On AWS the Lambda gets only the ARN and reads the value at runtime from Secrets Manager. Nothing sensitive is in code, in the repository, or in plain app settings."

**[ON SCREEN]** GitHub → Settings → Secrets and variables → Actions: *Secrets* empty, *Variables* populated.

---

## 9:00 – 10:00 · Costs and improvements

**[ON SCREEN]** Azure Cost analysis (current month) and AWS Cost Explorer; then both Budgets pages.

**SAY:** "Everything runs on free tiers or scales to zero: Static Web Apps free, Cosmos DB free tier, Container Apps with zero minimum replicas, and on AWS S3, Lambda and one Secrets Manager secret. So far the cost is about <X> dollars. I created budget alerts of five dollars on both accounts before building anything."

**[ON SCREEN]** README → "What I would improve".

**SAY:** "What I'd improve: narrower IAM permissions for the pipeline with a separate read-only plan role, managing the Entra app registrations in Terraform once a tenant admin can grant the permission, a dead-letter queue for the Lambda, image thumbnails, a custom domain, and a cookie-consent banner for analytics. After this recording I'm running the destroy workflow to remove everything. Thanks for watching."

**[ON SCREEN]** (Optional, if time) GitHub Actions → *destroy* → Run workflow, then cut.

---

## Tips
- Keep the recording under 10:00. If you're short on time, drop the `fake.png` demo and the optional 401 check.
- Record at 1080p, browser zoom 110–125 %.
- Upload to YouTube **Unlisted** (or OneDrive/Drive with "anyone with link"), test the link in a private window, then put it in the README.
