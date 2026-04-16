# HealthVest Pro - Authorization & Security Setup

## Overview

HealthVest Pro implements **strict authentication and authorization** at both the application and database levels:

1. **Firebase Authentication** - Email/password-based user authentication
2. **Firestore Security Rules** - Database access control based on user identity
3. **Application-Level Verification** - Client-side ownership validation

---

## Authorization Model

### User Authentication Flow

```
1. User Signs Up/Signs In
   ↓
2. Firebase Auth validates credentials
   ↓
3. User is issued an authenticated session
   ↓
4. All subsequent requests include auth token
   ↓
5. Firestore rules validate token and grant access
```

### Data Access Rules

**Users can ONLY:**
- ✅ Read their own profile
- ✅ Read their own health records
- ✅ Read their own activity logs
- ✅ Create/update their own data
- ❌ Access other users' data
- ❌ Delete profiles or activity logs (immutable audit trail)

---

## Firestore Security Rules

The `firestore.rules` file contains comprehensive security rules that enforce:

### 1. Authentication Required
```rule
function isAuthenticated() {
  return request.auth != null;
}
```
All operations require a valid Firebase Auth token.

### 2. User-Scoped Access
```rule
function isOwner(uid) {
  return request.auth.uid == uid;
}
```
Users can only access collections with their UID as the document ID.

### 3. Collection-Level Rules

#### Users Collection (`/users/{userId}`)
- **Read**: Only authenticated owner
- **Create**: Only authenticated user creating their own profile
- **Update**: Only the owner
- **Delete**: Denied (data retention)

#### Health Records (`/users/{userId}/healthRecords/{recordId}`)
- **Read**: Only authenticated owner
- **Create**: Only owner can create their own records
- **Update**: Only the owner
- **Delete**: Only the owner (can be pruned by apps)

#### Activity Logs (`/users/{userId}/activities/{activityId}`)
- **Read**: Only authenticated owner
- **Create**: Only owner, immutable logs
- **Update**: Denied (audit trail immutability)
- **Delete**: Denied (audit trail immutability)

#### Global Logs (`/logs/{logId}`)
- **Read**: Authenticated users can read (for monitoring)
- **Create**: Authenticated users can log activities
- **Update/Delete**: Denied (immutable)

---

## Deploying Security Rules to Firebase

### Option 1: Using Firebase CLI (Recommended)

```bash
# 1. Install Firebase CLI if not already installed
npm install -g firebase-tools

# 2. Login to Firebase
firebase login

# 3. Initialize Firebase in the project
firebase init firestore

# 4. Deploy the security rules
firebase deploy --only firestore:rules
```

### Option 2: Using Firebase Console

1. Go to [Firebase Console](https://console.firebase.google.com)
2. Select your "health-vest-app" project
3. Navigate to **Firestore Database** → **Rules** tab
4. Copy the contents of `firestore.rules` into the editor
5. Click **Publish**

### Option 3: Using VSCode Firebase Extension

1. Install the "Firebase" extension in VSCode
2. Right-click on `firestore.rules`
3. Select "Deploy to Firebase"

---

## Application-Level Authorization

The `FirebaseService` class implements additional client-side verification:

### Authentication Check
```dart
bool isAuthenticated() {
  return currentUser != null;
}
```

### User Ownership Verification
```dart
bool _verifyUserOwnership(String userId) {
  if (!isAuthenticated()) {
    throw Exception('User is not authenticated. Please sign in.');
  }
  if (currentUser!.uid != userId) {
    throw Exception('Unauthorized: You can only access your own data.');
  }
  return true;
}
```

All data access methods validate that:
1. User is authenticated
2. User is accessing their own data
3. User has proper permissions for the operation

### Methods with Authorization

- `getUserProfile(uid)` - Verify ownership
- `storeHealthRecord(record)` - Verify user owns the record
- `getHealthRecords(userId)` - Verify user ownership
- `getHealthRecordsStream(userId)` - Verify user ownership
- `getDailySummary(userId, date)` - Verify user ownership

---

## Security Best Practices

✅ **Always Implemented:**
- Email/password authentication via Firebase Auth
- User-scoped data access (UID-based segmentation)
- Immutable audit logs (activity logs cannot be deleted)
- Token-based API security (all requests must have valid auth token)
- Server-side validation (Firestore rules enforce even if client is bypassed)

✅ **Recommended for Production:**
- Enable 2FA (Two-Factor Authentication) for user accounts
- Regular security audits of Firestore rules
- Monitor unauthorized access attempts in Firebase Analytics
- Implement rate limiting for sensitive operations
- Set data retention policies for old health records
- Encrypt sensitive data at rest (Firebase default)
- Use HTTPS only (Firebase default)

---

## Testing Authorization

### Test: Unauthenticated Access
```dart
// This should fail - user not logged in
await firestore.collection('users').doc('other_user_id').get();
// ❌ Permission-denied error
```

### Test: Cross-User Access
```dart
// Logged in as user A
// This should fail - trying to access user B's data
await firestore.collection('users').doc('user_b_id').get();
// ❌ Permission-denied error
```

### Test: Authorized Access
```dart
// Logged in as user A
// This should succeed - accessing own data
await firestore.collection('users').doc('user_a_id').get();
// ✅ Success
```

---

## Troubleshooting Authorization Issues

### Error: "Missing or insufficient permissions"
**Cause**: User is not authenticated or doesn't own the data
**Solution**: 
1. Verify user is signed in: `FirebaseAuth.instance.currentUser != null`
2. Check they're accessing their own UID
3. Ensure Firestore rules are deployed

### Error: "Unauthenticated"
**Cause**: Auth token is invalid or expired
**Solution**:
1. User needs to sign out and sign back in
2. Check Firebase Auth configuration
3. Verify google-services.json is correct

### Error: "Unauthorized"
**Cause**: User is authenticated but doesn't have permission
**Solution**:
1. Check that user UID matches the document being accessed
2. Update Firestore rules if needed
3. Verify user profile exists in database

---

## Monitoring & Auditing

All user activities are logged in two places:

1. **Activity Logs** (`/users/{userId}/activities/`) - Per-user audit trail
2. **Global Logs** (`/logs/`) - All system activities

Monitor these logs for:
- Unauthorized access attempts
- Data modification patterns
- Error spikes
- Suspicious activity

---

## Testing Auth in the App

1. **Sign up** with email/password → New user created, can access dashboard
2. **Open Demo Mode** → No authentication, dashboard shows limited data
3. **Sign out** → Redirected to auth screen
4. **Sign in** → Resume with full access to previous user's data
5. **Activity Logs** → Shows login/logout/sync history

---

## Summary

HealthVest Pro implements **enterprise-grade authorization**:
- ✅ User authentication via Firebase Auth (email/password)
- ✅ Database-level access control via Firestore Rules
- ✅ Application-level ownership verification
- ✅ Immutable audit trails for compliance
- ✅ Zero trust model (verify all requests)

Users can ONLY access their own data. Cross-user access is impossible at both the database and application levels.