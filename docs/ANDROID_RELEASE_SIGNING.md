# Panduan Android Release Signing (Update Tanpa Uninstall)

Dokumen ini menjelaskan cara membuat **1 keystore permanen** dan menambahkannya ke **GitHub Repository Secrets** agar APK release hasil GitHub Actions (`build-staging.yml` dan `flutter-semver-release.yml`) selalu ditandatangani dengan key yang sama.

Dengan begitu, setiap kali ada build baru, kamu bisa langsung install menimpa aplikasi yang sudah terpasang di HP Android **tanpa uninstall** dan **tanpa kehilangan data/login**.

---

## Kenapa sebelumnya harus uninstall?

- Di `android/app/build.gradle`, sebelumnya `buildTypes.release` selalu memakai `signingConfigs.debug`.
- Setiap kali GitHub Actions menjalankan runner `ubuntu-latest`, runner tersebut membuat `debug.keystore` **acak yang baru**.
- Android menolak update jika signature APK baru berbeda dari APK lama (`INSTALL_FAILED_UPDATE_INCOMPATIBLE`).

---

## Step 1: Generate Keystore Permanen (`.jks`)

Jalankan perintah berikut **sekali saja** di terminal lokal (PowerShell / Command Prompt / Bash). Pastikan JDK (`keytool`) sudah terpasang.

```powershell
keytool -genkey -v -keystore cybeat-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias cybeat
```

Kamu akan diminta mengisi:
1. **Keystore password** → catat baik-baik (dipakai sebagai `ANDROID_KEYSTORE_PASSWORD`).
2. **Nama, organisasi, kota, negara** → boleh diisi sesuai proyek (misal: `CN=Cybeat`).
3. **Key password** → tekan `Enter` agar sama dengan keystore password (atau isi sendiri dan catat sebagai `ANDROID_KEY_PASSWORD`).

> **PENTING:** Simpan backup file `cybeat-release.jks` beserta password dan alias-nya di tempat aman (password manager / cloud drive privat). **Jangan commit file `.jks` atau `key.properties` ke Git.** (Sudah di-ignore di `android/.gitignore`.)

---

## Step 2: Convert Keystore ke Base64

### Windows (PowerShell)
```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("cybeat-release.jks")) | Set-Clipboard
```
Hasil Base64 otomatis tersalin ke clipboard.

### macOS / Linux / Git Bash
```bash
base64 -w 0 cybeat-release.jks   # Linux / Git Bash
base64 -i cybeat-release.jks | tr -d '\n'   # macOS
```

---

## Step 3: Tambahkan 4 GitHub Repository Secrets

Buka repository di GitHub:
**Settings → Secrets and variables → Actions → New repository secret**

Tambahkan keempat secret berikut:

| Name | Value |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | String Base64 dari Step 2 (1 baris tanpa spasi/enter) |
| `ANDROID_KEYSTORE_PASSWORD` | Password keystore dari Step 1 |
| `ANDROID_KEY_ALIAS` | Alias key (contoh: `cybeat`) |
| `ANDROID_KEY_PASSWORD` | Password key (sama dengan keystore password jika tadi tekan Enter) |

---

## Step 4: Verifikasi Workflow

Setelah 4 secret di atas ditambahkan:
- **`build-staging.yml`**: otomatis men-decode keystore ke `android/app/release-keystore.jks`, membuat `android/key.properties`, dan membangun APK dengan `--build-number=${{ github.run_number }}` agar `versionCode` selalu naik di setiap run.
- **`flutter-semver-release.yml`**: otomatis menggunakan keystore permanen yang sama untuk build APK & AAB produksi (memakai `versionCode` dari `pubspec.yaml`).

---

## Step 5: Transisi Pertama Kali di HP Android

1. Karena APK lama yang terpasang di HP sebelumnya ditandatangani dengan `debug.keystore` acak dari CI, **lakukan uninstall 1 kali saja** untuk build pertama yang memakai keystore permanen.
2. Install APK baru hasil workflow.
3. Mulai build berikutnya dan seterusnya, kamu bisa langsung install APK baru menimpa yang lama (`adb install -r ...` atau tap file APK langsung di HP) **tanpa uninstall**.

---

## Opsional: Build Release Lokal dengan Keystore yang Sama

Jika ingin build release dari komputer lokal dan tetap bisa menimpa APK hasil GitHub Actions:

1. Salin `cybeat-release.jks` ke `android/app/release-keystore.jks`.
2. Buat file `android/key.properties`:
   ```properties
   storePassword=PASSWORD_KEYSTORE_KAMU
   keyPassword=PASSWORD_KEY_KAMU
   keyAlias=cybeat
   storeFile=release-keystore.jks
   ```
3. Jalankan:
   ```powershell
   flutter build apk --release --dart-define=ENV=staging
   ```

Jika `android/key.properties` tidak ada, `android/app/build.gradle` otomatis fallback ke `signingConfigs.debug` agar development lokal tidak terganggu.

---

## Troubleshooting

| Error | Penyebab | Solusi |
| --- | --- | --- |
| `Missing Android signing secrets` di CI | Salah satu dari 4 secret belum diisi di GitHub | Pastikan keempat secret ada di **Settings → Secrets and variables → Actions** |
| `INSTALL_FAILED_UPDATE_INCOMPATIBLE` | APK di HP ditandatangani key berbeda (biasanya APK lama sebelum migrasi) | Uninstall 1x lalu install APK baru; setelah itu semua build berikutnya aman |
| `INSTALL_FAILED_VERSION_DOWNGRADE` | `versionCode` APK baru lebih kecil dari yang terpasang | Staging sudah otomatis memakai `github.run_number`; untuk lokal/prod naikkan `+N` di `pubspec.yaml` |
| `Keystore was tampered with, or password was incorrect` | Password/Base64 di secret salah atau terpotong | Generate ulang Base64 satu baris tanpa newline dan cek ulang `ANDROID_KEYSTORE_PASSWORD` |
