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
    apiKey: 'AIzaSyC91YfxpPA7CJNbwxYaJdH1MWxcK02dgT8',
    appId: '1:667249461726:android:93b8da93aa58c12a9e754f',
    messagingSenderId: '667249461726',
    projectId: 'health-vest-app',
    storageBucket: 'health-vest-app.firebasestorage.app',
  );
}
