import 'dart:convert';

import 'package:cybeat_music_player/common/utils/colorize_terminal.dart';
import 'package:cybeat_music_player/core/repositories/auth_repository.dart';
import 'package:cybeat_music_player/core/services/secure_storage_service.dart';
import 'package:get/get.dart';
import 'package:jwt_decoder/jwt_decoder.dart';

class AuthService extends GetxService {
  final _storage = Get.find<SecureStorageService>();
  final AuthRepository _authRepo = AuthRepository();

  RxInt userId = 0.obs;
  RxString fullName = "".obs;

  var accessToken = "".obs;
  DateTime? expiry;
  var isAccessTokenValid = false.obs;
  Future<String>? _refreshFuture;

  // Derived getter - KISS principle
  // KISS: Keep It Simple, Stupid
  bool get isAuthenticated => isAccessTokenValid.value;
  RxString get getAccessToken => accessToken;

  // * TICKET-20260216-01: Fix Null Check Operator Error
  // * Problem: `expiry!` was called even when `expiry` could be null, causing runtime crash.
  // * Solution: Use null-aware operator `?.` and specific boolean logic `?? true`.
  bool isExpired() => expiry?.isBefore(DateTime.now()) ?? true;

  // Fungsinya saat app launch pertama kali, untuk cek apakah ada token di devic,
  // dan apakah token tersebut masih valid atau sudah expired.
  // kalau valid, maka user tetap login. Kalau expired, maka token dihapus dan user harus login ulang.
  // kalau token tidak ada, maka user harus login.
  Future<AuthService> init() async {
    try {
      final token = await _storage.getAccessToken();
      final refresh = await _storage.getRefreshToken();

      // Jika token atau refresh token tidak ditemukan, maka langsung return tanpa melakukan validasi,
      // karena tidak ada token yang bisa divalidasi. User harus login ulang.
      if (token == null || refresh == null) return this;

      accessToken.value = token;
      expiry = _decodeExpiry(token);

      // * TICKET-20260216-01: Added error handling to prevent silent initialization failures
      // * Problem: Previous implementation swallowed errors or threw unhandled exceptions
      // * Solution: Wrap initialization logic in try-catch and log errors
      // Jika token sudah expired, maka langsung refresh token.
      // Jika refresh token juga expired, maka user harus login ulang.
      if (isExpired()) {
        try {
          await refreshJwtToken();
        } catch (e) {
          logWarning('AuthService init refresh failed: $e');
        }
      } else {
        isAccessTokenValid.value = true;
        setCredentials(
          aksesToken: accessToken.value,
          // Tidak perlu update refresh token saat init, karena belum ada perubahan token.
          newRefreshToken: "",
        );
      }
    } catch (e, stack) {
      logError('AuthService init error: $e\n$stack');
    }
    return this;
  }

  // Fungsinya untuk melakukan validasi token ke API, apakah refresh_token masih valid atau sudah expired.
  // Jika valid, maka generate access_token baru dan renew refresh_token.
  // Jika refresh_token expired (HTTP 400/401), maka token dihapus dan user harus login ulang.
  // Deduplicated via [_refreshFuture] agar request paralel tidak memicu double rotation.
  Future<String> refreshJwtToken() {
    final inFlight = _refreshFuture;
    if (inFlight != null) return inFlight;

    final future = _performRefreshJwtToken();
    _refreshFuture = future;
    future.whenComplete(() {
      if (identical(_refreshFuture, future)) {
        _refreshFuture = null;
      }
    });
    return future;
  }

  Future<String> _performRefreshJwtToken() async {
    final refreshToken = await _storage.getRefreshToken();

    if (refreshToken == null || refreshToken.isEmpty) {
      logout();
      throw Exception("No refresh token available");
    }

    final data = await _authRepo.refreshJwtToken(refreshToken: refreshToken);
    final int statusCode = int.tryParse(data['_status_code']?.toString() ?? '') ?? 0;

    if (data['status'] == 'success' && data['access_token'] != null) {
      final newAccessToken = data['access_token'].toString();
      final newRefreshToken = data['refresh_token']?.toString() ?? refreshToken;

      await _storage.saveTokens(
        accessToken: newAccessToken,
        refreshToken: newRefreshToken,
      );
      setCredentials(
        aksesToken: newAccessToken,
        newRefreshToken: newRefreshToken,
      );

      return newAccessToken;
    } else if (statusCode == 400 || statusCode == 401) {
      logout();
      throw Exception("Refresh token invalid (HTTP $statusCode)");
    } else {
      throw Exception(
        "Temporary error refreshing token (HTTP $statusCode): ${data['message']}",
      );
    }
  }

  // Fungsi untuk decode expiry dari JWT token, karena biasanya API tidak memberikan field expiry secara terpisah,
  // melainkan sudah termasuk dalam payload JWT token itu sendiri.
  DateTime _decodeExpiry(String jwt) {
    final payload = jsonDecode(
      utf8.decode(
        base64Url.decode(
          base64Url.normalize(jwt.split('.')[1]),
        ),
      ),
    );
    return DateTime.fromMillisecondsSinceEpoch(payload['exp'] * 1000);
  }

  void logout() {
    accessToken.value = "";
    isAccessTokenValid.value = false;
    fullName.value = "";
    userId.value = 0;
    expiry = null;
    _storage.clear();
  }

  void setCredentials({
    required String aksesToken,
    required String newRefreshToken,
  }) {
    isAccessTokenValid.value = true;
    accessToken.value = aksesToken;
    expiry = _decodeExpiry(aksesToken);
    _storage.saveTokens(
      accessToken: aksesToken,
      refreshToken: newRefreshToken,
    );
    final Map<String, dynamic> decodedToken = JwtDecoder.decode(aksesToken);
    userId.value = decodedToken[
        'sub']; // 'sub' biasanya digunakan untuk menyimpan user ID dalam JWT
    fullName.value = decodedToken['data']['name'];
  }

  Future<bool> registerUser(
    String name,
    String email,
    String password,
  ) async {
    try {
      final result = await _authRepo.createUser(
        name: name,
        email: email,
        password: password,
      );

      if (result['status'] == 'success') {
        final newAccess = result['access_token'].toString();
        final newRefresh = result['refresh_token'] != null
            ? result['refresh_token'].toString()
            : "";
        setCredentials(
          aksesToken: newAccess,
          newRefreshToken: newRefresh,
        );
        return true;
      } else {
        throw result['message'] ?? 'Registration failed';
      }
    } catch (e) {
      // Lempar kembali error agar ditangkap Controller
      rethrow;
    }
  }

  Future<bool> loginUser({
    required String email,
    required String password,
  }) async {
    try {
      final result = await _authRepo.loginUser(
        email: email,
        password: password,
      );

      if (result['status'] == 'success') {
        final newAccess = result['access_token'].toString();
        final newRefresh = result['refresh_token'] != null
            ? result['refresh_token'].toString()
            : "";
        setCredentials(
          aksesToken: newAccess,
          newRefreshToken: newRefresh,
        );
        return true;
      } else if (result['status'] == 'error' &&
          result['error'] == 'credentials_mismatch') {
        final errorMessage = result['message'] ?? 'Login failed';
        logWarning('Login failed for $email. Reason: $errorMessage');
        return false;
      } else {
        // Lempar pesan error spesifik dari API
        throw result['message'] ?? 'login failed';
      }
    } catch (e) {
      // Lempar kembali error agar ditangkap Controller
      rethrow;
    }
  }

  Future<bool> logoutUser({required String refreshToken}) async {
    try {
      final result = await _authRepo.logoutUser(refreshToken: refreshToken);
      if (result['status'] == 'success') {
        return true;
      } else {
        throw result['message'] ?? 'Logout failed';
      }
    } catch (e) {
      rethrow;
    }
  }
}
