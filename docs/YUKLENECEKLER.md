# Yüklenecek / teslim edilecek dosyalar

## 1. GitHub'a yüklenecek (hepsi `apiary-log` klasöründen, `git add .` ile gider)

```
.github/workflows/ci.yml
.github/workflows/deploy.yml
.github/workflows/destroy.yml
.gitignore
README.md
api/            (Dockerfile, .dockerignore, package.json, package-lock.json, src/, test/)
lambda/photo-processor/   (index.mjs, lib.mjs, index.test.mjs)
web/            (index.html, app.js, styles.css, config.js)
infra/azure/    (main.tf, variables.tf, outputs.tf, backend.hcl.example)
infra/aws/      (main.tf, variables.tf, outputs.tf, backend.hcl.example)
scripts/        (bootstrap-azure.ps1, bootstrap-entra.ps1, bootstrap-aws.ps1, set-redirect-uri.ps1)
docs/           (KURULUM.md, VIDEO-SCRIPT.md, YUKLENECEKLER.md, + cost.png ve diğer ekran görüntüleri)
```

İlk `terraform init` çalıştırırsan oluşan **`.terraform.lock.hcl`** dosyalarını da (`infra/azure` ve `infra/aws` içinde) commit'le. İstersen bu üç `docs/*.md` dosyasını yüklemeyebilirsin; zararı yok ama ödevde gerekmiyor.

## 2. GitHub'a YÜKLENMEYECEKLER (zaten `.gitignore`'da)

- `node_modules/`, `.terraform/`, `.build/`
- `*.tfstate*`, `*.tfvars`, `backend.hcl`
- `.env*`
- Kendi bilgisayarında oluşturduğun herhangi bir anahtar, token, parola notu

Kontrol komutu (push'tan önce):

```powershell
git ls-files | Select-String -Pattern "tfstate|tfvars|\.env|node_modules|backend\.hcl"
```

Çıktı **boş** olmalı. Bir şey çıkarsa `git rm --cached <dosya>` yap, sonra commit.

> Geçmişe yanlışlıkla secret girerse silmek yetmez (history'de kalır). Emin değilsen repoyu silip temiz yeniden oluştur.

## 3. README'ye sonradan eklenecek dosya/linkler

| Ne | Nereye | Nasıl |
|---|---|---|
| Maliyet ekran görüntüsü | `docs/cost.png` + README "Cost" bölümünde `![cost](docs/cost.png)` | Azure Cost analysis + AWS Cost Explorer (tek görselde birleştirebilirsin) |
| Bütçe alarmı ekran görüntüleri (isteğe bağlı ama güçlü) | `docs/budget-azure.png`, `docs/budget-aws.png` | Adım 4 ve 6 sonrası |
| Demo video linki | README en üst satır | YouTube Unlisted / OneDrive / Drive; linki gizli pencerede test et |
| Live URL | README en üst satır | Static Web App adresi (`https://….azurestaticapps.net`) (video sonrası destroy edilince çalışmayacağını not düş) |
| Takım katkıları | README "Team contributions" | Her üye için 1–2 cümle |

## 4. Hocaya teslim edilecekler

1. **GitHub repo linki** (Public; ya da hocaya erişim ver).
2. **Demo video linki** (README'de de olsun).
3. Gerekirse: takım üyelerinin adları ve katkıları (README'de).

## 5. Son kontrol listesi

- [ ] Repo public, README en üstte video linki var
- [ ] `ci` workflow'u bir PR'da yeşil çalışmış (Actions sekmesinde görünür)
- [ ] `deploy` workflow'u en az bir kez yeşil
- [ ] Actions → Secrets bölümü boş
- [ ] Maliyet görseli README'de
- [ ] Video ≤ 10 dk, link açılıyor
- [ ] Kayıttan sonra GitHub Actions `destroy` workflow'u çalıştırıldı (Azure'da `rg-apiary` kaynak grubu ve S3 bucket yok)
