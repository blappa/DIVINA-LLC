import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

class BiometricCredentials {
  const BiometricCredentials({
    required this.email,
    required this.password,
    required this.role,
  });

  final String email;
  final String password;
  final String role;

  factory BiometricCredentials.fromJson(Map<String, dynamic> json) {
    final email = json['email'];
    final password = json['password'];
    final role = json['role'];
    if (email is! String || password is! String || role is! String) {
      throw const FormatException('Identifiants biométriques invalides.');
    }
    return BiometricCredentials(email: email, password: password, role: role);
  }

  Map<String, String> toJson() => {
    'email': email,
    'password': password,
    'role': role,
  };
}

class BiometricLoginService {
  static const _credentialsKey = 'divina.biometric.credentials.v1';

  final _auth = LocalAuthentication();
  final _storage = const FlutterSecureStorage();

  bool get isSupportedPlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<List<BiometricType>> availableBiometrics() async {
    if (!isSupportedPlatform) return [];
    return _auth.getAvailableBiometrics();
  }

  Future<bool> authenticate(String reason) {
    return _auth.authenticate(
      localizedReason: reason,
      biometricOnly: true,
      persistAcrossBackgrounding: true,
    );
  }

  Future<BiometricCredentials?> readCredentials() async {
    final saved = await _storage.read(key: _credentialsKey);
    if (saved == null) return null;
    final decoded = jsonDecode(saved);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Identifiants biométriques invalides.');
    }
    return BiometricCredentials.fromJson(decoded);
  }

  Future<void> saveCredentials(BiometricCredentials credentials) {
    return _storage.write(
      key: _credentialsKey,
      value: jsonEncode(credentials.toJson()),
    );
  }

  Future<void> clearCredentials() => _storage.delete(key: _credentialsKey);
}
