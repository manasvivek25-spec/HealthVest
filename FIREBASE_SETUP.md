# Firebase Setup Guide for Health Vest App

## 📋 What Was Added

✅ **Firebase Authentication** - Email/Password login  
✅ **Firestore Database** - Store health metrics  
✅ **Periodic Sync** - Every 5 minutes  
✅ **User Profiles** - Track individual health data  
✅ **Data Models** - HealthRecord and UserProfile  
✅ **Auth Screen** - Beautiful login/signup UI  

## 🔧 Setup Instructions

### Step 1: Create Firebase Project
1. Go to [Firebase Console](https://console.firebase.google.com/)
2. Click "Create a new project"
3. Name it "health-vest-app" (or your choice)
4. Don't enable Google Analytics yet

### Step 2: Register Android App
1. In Firebase Console, click **Add App** →  Android
2. Package name: `com.example.health_vest_app`
3. App nickname: `Health Vest App`
4. Click **Register App**
5. Download `google-services.json`
6. Place it at: `android/app/google-services.json`

### Step 2b: Update Android Gradle Files (Kotlin DSL)

**Edit `android/build.gradle.kts`** (project level):

Add to `pluginManagement` section:
```gradle
pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
```

Add to `plugins` section (inside the first block):
```gradle
plugins {
    id("com.google.gms.google-services") version "4.4.0" apply false
}
```

**Edit `android/app/build.gradle.kts`** (app level):

Add to `plugins` section at the top:
```gradle
plugins {
    id("com.android.application")
    id("kotlin-android")
    id("com.google.gms.google-services")
}
```

Add to `dependencies` section:
```gradle
dependencies {
    // Firebase
    implementation(platform("com.google.firebase:firebase-bom:32.7.0"))
    implementation("com.google.firebase:firebase-auth-ktx")
    implementation("com.google.firebase:firebase-firestore-ktx")
    implementation("com.google.firebase:firebase-core")
}
```

### Step 3: Get Firebase Config
1. Go to **Project Settings** (gear icon)
2. Click **Android** app
3. Scroll down to `google-services.json` section
4. Copy these credentials:
   - API Key
   - App ID (from json file)
   - Messaging Sender ID (from json file)
   - Project ID

### Step 4: Update Firebase Options
Edit `lib/firebase_options.dart` and replace:

```dart
static const FirebaseOptions android = FirebaseOptions(
  apiKey: 'YOUR_ANDROID_API_KEY',  // Paste API Key
  appId: 'YOUR_ANDROID_APP_ID',      // Paste App ID
  messagingSenderId: 'YOUR_MESSAGING_SENDER_ID',
  projectId: 'your-firebase-project-id',  // Paste Project ID
  storageBucket: 'your-firebase-project-id.appspot.com',
);
```

### Step 5: Enable Firestore
1. In Firebase Console, go to **Firestore Database**
2. Click **Create Database**
3. Select **Start in test mode** (for development)
4. Choose region closest to you
5. Click **Create**

### Step 6: Enable Authentication
1. Go to **Authentication** → **Sign-in method**
2. Click **Email/Password**
3. Enable it and click **Save**

### Step 7: Run the App
```bash
flutter pub get
flutter run -d CPH2487
```

## 📊 Database Structure

```
users/
  {userId}/
    email: string
    displayName: string
    createdAt: timestamp
    
  {userId}/healthRecords/
    {recordId}/
      userId: string
      timestamp: timestamp
      heartRate: int
      spo2: int
      steps: int
      postureAngle: float
```

## 🔐 Firestore Security Rules (Development)

Go to **Firestore** → **Rules** and use:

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

## ✨ Features Implemented

### Authentication
- Email/Password signup
- Email/Password login
- Logout button
- Session persistence

### Data Sync
- Automatic sync every 5 minutes
- Store: Heart Rate, SpO2, Steps, Posture Angle
- Timestamp tracked
- User-specific storage

### Data Retrieval
- Get health records by date range
- Daily summary stats
- Real-time stream capability

## 🧪 Testing

1. **Create Account**: Tap "Sign Up", enter email/password
2. **Dashboard**: Access health metrics
3. **Auto Sync**: Data syncs every 5 minutes
4. **Logout**: Use top-right logout button to sign out
5. **Demo Mode**: Button on login for testing without account

## ⚠️ Important Notes

- Test mode is good for development but needs production rules
- Data is stored with user UID as key (secure)
- Periodic sync prevents data loss
- Demo mode works without Firebase
- All data encrypted in transit

## 🐛 Troubleshooting

**Build fails with Firebase error**: Ensure `google-services.json` is placed correctly

**Authentication fails**: Check Firebase Auth is enabled in console

**Data not syncing**: Verify Firestore database is created and rules allow this user

**Lost connection**: The app continues to work in demo mode

---

✅ **Setup Complete!** Your app now has a complete backend with user authentication and cloud data storage.
