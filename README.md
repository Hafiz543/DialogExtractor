# Dialog Extractor

APK Flutter untuk memodifikasi bahasa game. Rewrite dari nol dari
Gametranslator v0.2.0 (proyek lama di `../game-translator-app`, tidak
diubah/dihapus).

## Alur

1. **Pilih file** — XML, JSON, TXT, CSV, atau ZIP berisi file-file itu.
   APK memindai dan mendeteksi kandidat dialog.
2. **Pilah dengan AI** — Gemini (Google AI Studio, gratis) memilah mana
   yang dialog beneran vs bukan (nama file suara, perintah, nama event,
   kode). API key dimasukkan sendiri di APK, hanya tersimpan lokal di HP
   (`shared_preferences`). Kandidat dikirim **batch 50 item/request**
   supaya hemat kuota free tier. Tanpa key pun bisa lanjut manual:
   centang sendiri, lalu export draft.
3. **Draft & Terjemah** — hasil pilahan jadi draft (ID 1-based global).
   Export draft JSON dan/atau TXT, kirim ke AI chat (mis. Muse) untuk
   diterjemahkan, lalu import hasilnya balik. Ada juga tombol
   "Terjemah via Gemini" (batch, opsional).
4. **Export hasil** — terjemahan dipasang otomatis ke lokasi asalnya di
   file game, mengganti bahasa lama. Struktur file/ZIP dipertahankan.

## Format draft

- JSON: `{"app":"DialogExtractor","version":1,"source":...,"count":N,"items":[{"id":1,"file":...,"location":...,"source":...,"translation":""}]}`
  (saat import, alias `"translated"` juga diterima).
- TXT: satu baris per item, `[001] teks`. Jangan ubah nomor dan kode
  seperti `\C[14]` / `\V[181]`.

Import divalidasi dulu semuanya: JSON rusak, ID duplikat, atau baris TXT
tidak dikenali = **tidak ada yang diterapkan**. ID tidak dikenal dilaporkan,
terjemahan kosong tidak menimpa, kode/placeholder yang hilang di
terjemahan dilaporkan sebagai warning.

## Build

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

Workflow GitHub Actions ada di `.github/workflows/build-apk.yml`
(nama repo yang disarankan: **DialogExtractor** — repo belum dibuat,
file workflow harus ditambah manual lewat web GitHub karena file
workflow tidak bisa di-push lewat API).
