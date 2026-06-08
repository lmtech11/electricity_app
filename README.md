# مولدات النور - Lebanese Electricity Generator Subscription Management System

Full-stack system for managing electricity generator subscriptions with a Node.js backend, Flutter collector app (mobile), and Flutter admin app (mobile + desktop).

## Project Structure

```
/backend          → Node.js + Express + SQLite (sql.js) REST API
/collector-app    → Flutter mobile app for collectors (جباة)
/admin-app        → Flutter responsive app for admins (mobile + desktop)
```

## Backend Setup

```bash
cd backend
npm install
npm run seed
npm start
```

The server runs on `http://localhost:3000`.

## Collector App Setup (Flutter Mobile)

```bash
cd collector-app
flutter pub get
flutter run
```

Build APK:
```bash
flutter build apk --release
```

## Admin App Setup (Flutter Mobile + Desktop)

```bash
cd admin-app
flutter pub get
```

Run on mobile:
```bash
flutter run
```

Run on Windows desktop:
```bash
flutter run -d windows
```

Build APK (mobile):
```bash
flutter build apk --release
```

Build EXE (Windows desktop):
```bash
flutter build windows --release
```

## Changing API Base URL for Production

### Backend
Set the `PORT` environment variable or edit the default in `backend/src/index.js`.

### Collector App
Edit `collector-app/lib/config/api_config.dart`:
```dart
static const String baseUrl = 'http://YOUR_SERVER_IP:3000';
```

### Admin App
Edit `admin-app/lib/config/api_config.dart`:
```dart
static const String baseUrl = 'http://YOUR_SERVER_IP:3000';
```

For Android emulator use `http://10.0.2.2:3000` (maps to host localhost).
For physical Android device use the actual server IP (e.g. `http://192.168.1.100:3000`).

## Default Login Credentials

### Admin Account
- Phone: `03000001`
- Password: `admin123`

### Collector Accounts
- Phone: `03000002` (خالد الجابي)
- Password: `col123`

- Phone: `03000003` (محمود الجابي)
- Password: `col123`

## API Endpoints

| Method | Endpoint | Description |
|--------|----------|-------------|
| POST | `/api/auth/login` | Login - returns JWT |
| GET | `/api/collectors` | List all collectors |
| GET | `/api/collectors/:id/stats` | Collector monthly stats |
| GET | `/api/subscribers` | List subscribers (with filters) |
| GET | `/api/subscribers/:id` | Subscriber full detail |
| GET | `/api/subscribers/collector/:id` | Subscribers by collector |
| POST | `/api/subscribers` | Add subscriber |
| PUT | `/api/subscribers/:id` | Update subscriber |
| POST | `/api/readings` | Save meter reading (multipart) |
| GET | `/api/readings/subscriber/:id` | Reading history |
| GET | `/api/invoices` | List invoices (with filters) |
| GET | `/api/invoices/:id` | Invoice detail |
| POST | `/api/invoices` | Create invoice |
| POST | `/api/payments` | Record payment |
| GET | `/api/debts` | List open debts |
| POST | `/api/debts/settle/:id` | Settle a debt |
| GET | `/api/dashboard/stats` | Admin dashboard statistics |
| GET | `/api/users` | List all users |
| POST | `/api/users` | Create user |
| PUT | `/api/users/:id` | Update user |
| DELETE | `/api/users/:id` | Delete user |

All routes except `/api/auth/login` require `Authorization: Bearer <token>` header.
