# Adım adım kurulum (Azure + AWS)

Toplam süre: ilk kez yapıyorsan yaklaşık 1,5–2 saat. Sırayı bozma; her adım bir öncekine bağlı.

Hangi hesap ne için:
- **Azure** → front end (Static Web Apps), API (Container Apps), veritabanı (Cosmos DB), secret'lar (Key Vault), kullanıcı girişi (Entra ID)
- **AWS** → fotoğraf deposu (S3) ve olayla tetiklenen fonksiyon (Lambda)
- **Google** → yalnızca Analytics (GA4)

---

## ADIM 0 — Programlar (çoğu kurulu)

Kurulu: Git, Azure CLI, AWS CLI, Terraform, GitHub CLI. Kontrol (yeni bir PowerShell'de):

```powershell
git --version; az version; aws --version; terraform -version; gh --version
```

---

## ADIM 1 — Azure hesabı ve MFA

1. Azure for Students doğrulamanı tamamla, portal.azure.com'a gir. **Subscriptions** sayfasında aboneliğin ("Azure for Students") görünmeli.
2. **MFA zorunludur** (Microsoft, Azure'a girişte herkes için zorunlu kıldı; atlanamaz). Ekrandaki yönergeyle **Microsoft Authenticator** uygulamasını telefona kur ve hesabı ekle (2 dk). SMS/arama seçeneği de olabilir. Bu yalnızca senin etkileşimli girişin için; GitHub Actions OIDC kullandığı için MFA'dan etkilenmez.
3. Terminalde (tenant ID'ni portalda *Microsoft Entra ID → Overview*'dan al):

```powershell
az login --tenant <TENANT-ID>
az account list -o table
```

Çıktıdaki `SubscriptionId` değerini ve tenant ID'yi not al.

---

## ADIM 2 — GitHub reposu

```powershell
gh auth login
cd C:\Users\anemoia\Desktop\apiary-log
git init -b main
git add .
git status
```

`git status` çıktısında `node_modules`, `.terraform`, `*.tfstate`, `backend.hcl`, `*.tfvars` **olmamalı**.

> ⚠️ Henüz **push etme**. Önce Adım 3–7'yi bitir.

```powershell
git commit -m "Initial commit"
gh repo create muazatik/apiary-log --public --source . --remote origin
```

---

## ADIM 3 — Google Analytics 4

1. analytics.google.com → **Admin → Create → Property** (ad: Apiary Log).
2. **Data streams → Add stream → Web** → URL olarak şimdilik `https://example.com` yaz.
3. **Measurement ID**'yi (`G-XXXXXXXXXX`) not al.

---

## ADIM 4 — Azure bootstrap (bütçe + state + GitHub kimliği)

```powershell
Set-ExecutionPolicy -Scope Process Bypass
cd C:\Users\anemoia\Desktop\apiary-log
./scripts/bootstrap-azure.ps1 -SubscriptionId <ABONELIK-ID> -GithubRepo muazatik/apiary-log -AlertEmail muazatiktr@gmail.com
```

Sırayla: **5 USD bütçe alarmı** → state storage → GitHub için Entra uygulaması + federated credential → rol atamaları. Sonunda 5 değer basar: `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`, `TFSTATE_RG`, `TFSTATE_SA`. Kopyala.

Ekran görüntüsü: Cost Management → Budgets → `apiary-budget`.

Öğrenci aboneliğinde hata çıkarsa (ör. "not allowed", "policy"), mesajı bana yapıştır.

---

## ADIM 5 — Entra uygulama kayıtları (giriş için)

Aynı `az login` oturumunda (aynı tenant):

```powershell
./scripts/bootstrap-entra.ps1
```

İki uygulama oluşturur ve şunları basar: `ENTRA_CLIENT_ID`, `AWS_FEDERATION_AUDIENCE`. Kopyala.

Hata verirse ("insufficient privileges" / uygulama kaydı yasak) okul tenant'ı öğrencilerin uygulama kaydetmesini kapatmış demektir; hatayı bana yapıştır, alternatif akışı kurarız.

---

## ADIM 6 — AWS bootstrap

```powershell
aws login
aws sts get-caller-identity
./scripts/bootstrap-aws.ps1 -GithubRepo muazatik/apiary-log -AlertEmail muazatiktr@gmail.com
```

Basılan değerleri kopyala: `AWS_ROLE_ARN`, `AWS_ACCOUNT_ID`, `AWS_REGION`, `TFSTATE_BUCKET_AWS`. Gelen **AWS Budgets onay e-postasını** onayla. Ekran görüntüsü: Billing → Budgets → `apiary-monthly`.

---

## ADIM 7 — GitHub değişkenlerini gir

Repo → **Settings → Secrets and variables → Actions → Variables → New repository variable**. **Secrets'a hiçbir şey girme.** 12 değişken:

| Ad | Kaynak |
|---|---|
| AZURE_CLIENT_ID, AZURE_TENANT_ID, AZURE_SUBSCRIPTION_ID, TFSTATE_RG, TFSTATE_SA | Adım 4 |
| ENTRA_CLIENT_ID, AWS_FEDERATION_AUDIENCE | Adım 5 |
| AWS_ROLE_ARN, AWS_ACCOUNT_ID, AWS_REGION, TFSTATE_BUCKET_AWS | Adım 6 |
| GA_MEASUREMENT_ID | Adım 3 |

Opsiyonel: `AZURE_LOCATION` ve `AZURE_SWA_LOCATION` (öğrenci aboneliği bazı bölgeleri kısıtlar; varsayılan `westeurope`. Deploy "RequestDisallowedByPolicy" ile kırılırsa hatadaki izinli bölgelerden birini yaz. Static Web Apps için seçenekler: westeurope, centralus, eastus2, eastasia, westus2).

(İstersen bunları ben `gh variable set` ile girerim.)

---

## ADIM 8 — İlk deploy

```powershell
git push -u origin main
```

Repo → **Actions** → `deploy`: test → image → azure → aws → web.

**İlk seferde:**
1. `image` işi yeşil olunca repo ana sayfası → **Packages** → `apiary-log-api` → **Package settings → Change visibility → Public**.
2. `azure` işi paket public olmadan başladıysa image'ı çekemez ve kırmızı olur. Paketi public yaptıktan sonra **Re-run failed jobs**.
3. Süre: 10–15 dk.

`azure` işi yeşil olunca job **Summary** sayfasında front-end adresini görürsün (`https://....azurestaticapps.net`). Sonra **bir kez**:

```powershell
./scripts/set-redirect-uri.ps1 -ClientId <ENTRA_CLIENT_ID> -WebUrl https://<web-adresin>
```

(Bu olmadan giriş "redirect URI mismatch" hatası verir.) Adresi README'nin başına "Live URL" olarak yaz.

---

## ADIM 9 — Uygulamayı doğrula

1. Adresi aç → **Sign in with Microsoft** → **okul hesabınla** giriş yap (uygulama tek kiracılı: yalnızca bu tenant'ın kullanıcıları girebilir) → izin ekranını kabul et.
2. **Add hive** → kovan ekle → seç → denetim formunu doldur, JPG/PNG ekle → **Save inspection**.
3. Fotoğraf "processing…" görünür, birkaç saniye sonra küçük resim gelir (S3 → Lambda → Azure API zinciri çalışıyor demektir).
4. GA4 → **Reports → Realtime**: `upload_photo`, `create_hive` olayları.
5. İlk istek yavaşsa normal (API sıfıra ölçeklenmiş, soğuk başlangıç 5–15 sn).

Hata ayıklama:

| Belirti | Bak |
|---|---|
| `azure` job'u `RequestDisallowedByPolicy` | Adım 7'deki `AZURE_LOCATION` / `AZURE_SWA_LOCATION` |
| Cosmos "free tier" hatası | Aboneliğinde zaten bir free-tier Cosmos hesabı olabilir; bana yaz |
| Giriş: `AADSTS50011` redirect URI | `set-redirect-uri.ps1` çalıştırıldı mı |
| Giriş sonrası 401 | F12 → Network; `config.js` içinde `clientId` GUID mi? `web` job'u çalıştı mı? |
| CORS hatası | Container App `ALLOWED_ORIGIN` = SWA adresi mi |
| Fotoğraf "processing…"da kalıyor | AWS CloudWatch → `/aws/lambda/apiary-photo-processor` |
| Fotoğraf yüklenmiyor / 500 | Azure portal → Container App → Log stream; STS `AccessDenied` ise AWS OIDC provider/role koşulları |

Takıldığın hatayı bana yapıştır.

---

## ADIM 10 — Pipeline gösterimi için PR

```powershell
git checkout -b demo-change
# örn. web/index.html içinde başlığı küçük bir şekilde değiştir
git commit -am "Demo: small UI change"
git push -u origin demo-change
gh pr create --fill
```

`ci` workflow'u çalışır; **Summary**'de Azure ve AWS plan çıktılarını görürsün. Videoda merge'e basıp `deploy`'un başladığını gösterirsin.

---

## ADIM 11 — README'yi tamamla

Doldur: video linki, Live URL, maliyet ekran görüntüsü (`docs/cost.png`: Azure **Cost analysis** + AWS **Cost Explorer**; deploy'dan 1–2 gün sonra anlamlı), takım katkıları.

---

## ADIM 12 — Video → yok etme

Video scripti: `docs/VIDEO-SCRIPT.md`. Kayıttan sonra GitHub → **Actions → destroy → Run workflow** → kutuya `destroy` yaz. AWS ve Azure kaynaklarını siler. Bootstrap kaynakları ve Entra uygulama kayıtları kalır; ücretsizdir.

> Kayıttan önce destroy etme. Yeniden kurmak istersen `deploy` workflow'unu **Run workflow** ile çalıştır; redirect URI adresi değişirse `set-redirect-uri.ps1`'i tekrar çalıştır.
