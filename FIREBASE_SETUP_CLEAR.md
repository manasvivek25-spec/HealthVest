# 🔥 Firebase Setup - Step by Step

## 📱 For Android (Kotlin DSL)

### STEP 1: Create Firebase Project
1. Go to https://console.firebase.google.com/
2. Click **"Create a project"**
3. Project name: `health-vest-app`
4. Click **Continue** → Skip Analytics → **Create project**

### STEP 2: Register Your Android App
1. Click **Add App** → Select **Android**
2. **Package name**: `com.example.health_vest_app` (must match)
3. **App nickname**: `Health Vest App`
4. Click **Register app**
5. **Download `google-services.json`**
6. Place it here: `android/app/google-services.json`

### STEP 3: Update build.gradle.kts Files

#### File: `android/build.gradle.kts` (PROJECT LEVEL)

Add Google Services plugin to top of file:

```kotlin
buildscript {
    repositories {
        google()
        mavenCentral()
    }
}

plugins {
    id("com.google.gms.google-services") version "4.4.0" apply false
}
```

#### File: `android/app/build.gradle.kts` (APP LEVEL)

At the top, add to `plugins`:

```kotlin
plugins {
    id("com.android.application")
    id("kotlin-android")
    id("com.google.gms.google-services")  // ADD THIS LINE
}
```

In `dependencies` section, add:

```kotlin
dependencies {
    // Firebase BOM (manages versions)
    implementation(platform("com.google.firebase:firebase-bom:32.7.0"))
    implementation("com.google.firebase:firebase-auth-ktx")
    implementation("com.google.firebase:firebase-firestore-ktx")
    
    // ... rest of dependencies
}
```

### STEP 4: Get Your Firebase Credentials

1. Go to **Firebase Console** → Your Project → **Settings** ⚙️
2. Click **Android** app
3. Copy from `google-services.json` file:
   - **API Key** (from google-services.json)
   - **App ID** (from google-services.json)
   - **Sender ID** (from google-services.json - "gcm_sender_id")
   - **Project ID** (visible in settings)

### STEP 5: Update `lib/firebase_options.dart`

Replace content with:

```dart
import 'package:firebase_core/firebase_core.dart';
import 'dart:io' show Platform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (Platform.isAndroid) {
      return android;
    }
    throw UnsupportedError('Platform not supported');
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'YOUR_API_KEY_FROM_GOOGLE_SERVICES_JSON',
    appId: 'YOUR_APP_ID_FROM_GOOGLE_SERVICES_JSON',
    messagingSenderId: 'YOUR_SENDER_ID_FROM_GOOGLE_SERVICES_JSON',
    projectId: 'your-firebase-project-id',
    storageBucket: 'your-firebase-project-id.appspot.com',
  );
}
```

### STEP 6: Enable Firebase Services

#### Enable Authentication:
1. Go to **Authentication** in Firebase Console
2. Click **Get Started**
3. Select **Email/Password**
4. Toggle **Enable** → Click **Save**

#### Enable Firestore:
1. Go to **Firestore Database** in Firebase Console
2. Click **Create Database**
3. Select **Start in test mode** (for development)
4. Choose region → **Create**

### STEP 7: Set Firestore Security Rules

1. In **Firestore Database** → **Rules** tab
2. Replace with:

```
rules_version = '2';
service cloud.firestore {
  match /databases/{database}/documents {
    match /users/{userId} {
      allow read, write: if request.auth.uid == userId;
      
      match /healthRecords/{record} {
        allow read, write: if request.auth.uid == userId;
      }
    }
  }
}
```

3. Click **Publish**

### STEP 8: Update Android Package Name (if needed)

In `android/app/build.gradle.kts`:

```kotlin
android {
    namespace = "com.example.health_vest_app"
    
    defaultConfig {
        applicationId = "com.example.health_vest_app"
        // ...
    }
}
```

### STEP 9: Run the App

```bash
flutter clean
flutter pub get
flutter run -d CPH2487
```

---

## ✅ Verification Checklist

- [ ] Firebase project created
- [ ] Android app registered in Firebase
- [ ] `google-services.json` placed in `android/app/`
- [ ] `build.gradle.kts` files updated with Firebase plugin
- [ ] Firebase credentials copied to `firebase_options.dart`
- [ ] Authentication enabled (Email/Password)
- [ ] Firestore Database created
- [ ] Security rules published
- [ ] `flutter pub get` run
- [ ] App launches and shows login screen

---

## 🧪 Testing

1. **Sign Up**: Create account with email/password
2. **Dashboard**: See health metrics after login
3. **Auto Sync**: Data syncs every 5 minutes
4. **Logout**: Click logout button to sign out
5. **Check Firestore**: Verify data appears in Firebase Console

---

## 📍 Where to Find Credentials

| Credential | Location |
|-----------|----------|
| API Key | `google-services.json` → `"api_key": "key": "..."`  |
| App ID | `google-services.json` → `"app_id": "..."` |  
| Sender ID | `google-services.json` → `"gcm_sender_id": "..."` |
| Project ID | Firebase Settings → "Project ID" field |
| Storage Bucket | Firebase Settings → "Storage Bucket" field |

---

## 🐛 Troubleshooting

**Error: "google-services.json not found"**
- Check file is at: `android/app/google-services.json`

**Error: "Could not find com.google.gms:google-services"**
- Ensure `build.gradle.kts` (project level) has Google Services plugin

**Auth not working**
- Enable Email/Password in Firebase → Authentication → Sign-in methods

**Data not syncing**
- Check Firestore Database exists
- Verify security rules are published
- Check userID matches in rules

**App won't build**
- Run `flutter clean`
- Run `flutter pub get`
- Check `minSdk` is 21+ in `build.gradle.kts`

---

## 🔐 Important Notes

✅ Test mode allows any signed-in user to read/write  
✅ Production rules restrict to user's own data  
✅ Data encrypted in transit  
✅ All data synced to cloud every 5 minutes  
✅ Demo mode works without Firebase  

Ready? Start with **STEP 1**! 🚀
