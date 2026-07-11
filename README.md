# Electricity Generator Management System

A comprehensive platform for managing electricity generator subscriptions, billing, and collections in Lebanon. Built with Flutter (mobile + desktop) and Node.js/Express backend.

**Language:** Arabic (RTL) UI with full bilingual support

---

## 📋 Project Structure

```
electricity-app/
├── admin-app/           # Admin dashboard (Flutter: iOS, Android, Windows)
├── collector-app/       # Field collector app (Flutter: iOS, Android)
├── backend/             # REST API backend (Node.js/Express)
└── README.md            # This file
```

---

## 🚀 Quick Start

### Prerequisites
- **Flutter** 3.10+ (install from https://flutter.dev)
- **Node.js** 18+ (install from https://nodejs.org)
- **Android SDK** (for mobile) or **Windows Visual Studio** (for desktop)

### Backend Setup
```bash
cd backend
npm install
npm start
# Server: http://localhost:3000
```

### Admin App (Mobile + Windows)
```bash
cd admin-app
flutter pub get
flutter run -d windows  # Desktop
flutter build apk --release --target-platform android-arm64,android-x64  # Android
```

### Collector App (Mobile)
```bash
cd collector-app
flutter pub get
flutter run  # Android/iOS
flutter build apk --release --target-platform android-arm64
```

---

## 🎨 Features

### Admin App
- Dashboard with real-time stats
- Subscriber management & invoicing
- Payment tracking & debt settlement
- Annual reports (Arabic PDF)
- Multi-zone support
- Professional blue theme

### Collector App
- Meter reading with mandatory photo
- OCR-powered reading detection
- WhatsApp integration
- Offline-first architecture
- Matching admin theme

### Backend
- JWT authentication
- REST API (CRUD)
- SQLite database
- File upload support
- CORS enabled

---

## 🔐 Security

⚠️ **NEVER COMMIT:**
- `.env` files
- `*.keystore`, `*.key`, `*.pem`
- `key.properties`
- Firebase/Google keys

See `.gitignore` for protected files.

---

## 📊 Build Output Files

**Admin App:**
- Debug APK: `admin-app/build/app/outputs/flutter-apk/app-debug.apk` (86.9 MB)
- Release Bundle: `admin-app/build/app/outputs/bundle/release/app-release.aab` (36.6 MB)

**Collector App:**
- Debug APK: `collector-app/build/app/outputs/flutter-apk/app-debug.apk` (189.2 MB)
- Release APK: `collector-app/build/app/outputs/flutter-apk/app-release.apk` (20.6 MB)

---

## 🌐 Deployment

### VPS (Ubuntu/Debian)
```bash
git clone https://github.com/lmtech11/electricity_app.git
cd electricity-app/backend
npm install
npm install -g pm2
pm2 start src/index.js --name electricity-backend
pm2 startup && pm2 save
```

Configure nginx as reverse proxy, enable HTTPS with certbot.

---

## 📱 Configuration

**Development:** Hardcoded to `192.168.10.78:3000` (LAN)  
**Production:** Use `--dart-define=API_BASE_URL=https://yourdomain.com`

```bash
flutter build apk --release --dart-define=API_BASE_URL=https://api.yourdomain.com
```

---

## 🎯 Theme Colors

- Primary: `#0D47A1` (Dark Blue)
- Success: `#00C853` (Green)
- Error: `#D32F2F` (Red)
- Background: White

---

## ⚠️ Known Limitations

- 32-bit ARM not supported (use arm64+x64)
- Requires Windows Visual Studio C++ for desktop builds
- SQLite max ~5MB per mobile

---

## 📄 License

Proprietary — LM Tech Solutions

---

**Version:** 1.0.0  
**Last Updated:** 2026-07-09  
**Maintainer:** Majdy Yantani (majd.yantani@gmail.com)
