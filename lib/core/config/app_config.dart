import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

/// AppConfig centralizes all environmental variables and backend endpoints
class AppConfig {
  static const String defaultSupabaseUrl = '';
  static const String defaultSupabaseAnonKey = '';
  static const String defaultGoogleWebClientId = '';
  static const String defaultGeminiApiKey = '';

  static Future<void> initialize() async {
    try {
      await dotenv.load(fileName: '.env');
    } catch (_) {
      // .env file not present or not bundled in assets; will use defaults
    }

    if (!kIsWeb && Platform.isAndroid) {
      try {
        const channel = MethodChannel('com.fairshare.app/updater');
        final ver = await channel.invokeMethod<String>('getAppVersion');
        if (ver != null && ver.isNotEmpty) {
          _runtimeAppVersion = ver;
        }
      } catch (_) {
        // Fallback to defaultAppVersion
      }
    }
  }

  static String get supabaseUrl {
    const envUrl = String.fromEnvironment('SUPABASE_URL');
    if (envUrl.isNotEmpty) return envUrl;
    if (dotenv.isInitialized) {
      return dotenv.env['SUPABASE_URL'] ??
          dotenv.env['EXPO_PUBLIC_SUPABASE_URL'] ??
          defaultSupabaseUrl;
    }
    return defaultSupabaseUrl;
  }

  static String get supabaseAnonKey {
    const envKey = String.fromEnvironment('SUPABASE_ANON_KEY');
    if (envKey.isNotEmpty) return envKey;
    if (dotenv.isInitialized) {
      return dotenv.env['SUPABASE_ANON_KEY'] ??
          dotenv.env['EXPO_PUBLIC_SUPABASE_ANON_KEY'] ??
          defaultSupabaseAnonKey;
    }
    return defaultSupabaseAnonKey;
  }

  static String get googleWebClientId {
    const envId = String.fromEnvironment('GOOGLE_WEB_CLIENT_ID');
    if (envId.isNotEmpty) return envId;
    if (dotenv.isInitialized) {
      return dotenv.env['GOOGLE_WEB_CLIENT_ID'] ??
          dotenv.env['EXPO_PUBLIC_GOOGLE_WEB_CLIENT_ID'] ??
          defaultGoogleWebClientId;
    }
    return defaultGoogleWebClientId;
  }

  static const String defaultGithubRepo = 'lk-03/FairShare';
  static const String defaultAppVersion = '2026.12.02.27';
  static String _runtimeAppVersion = defaultAppVersion;
  static String get appVersion {
    const envVersion = String.fromEnvironment('APP_VERSION');
    if (envVersion.isNotEmpty) return envVersion;
    return _runtimeAppVersion;
  }

  static set runtimeAppVersion(String v) => _runtimeAppVersion = v;

  static String get githubRepo {
    const envRepo = String.fromEnvironment('GITHUB_REPO');
    if (envRepo.isNotEmpty) return envRepo;
    if (dotenv.isInitialized) {
      return dotenv.env['GITHUB_REPO'] ?? defaultGithubRepo;
    }
    return defaultGithubRepo;
  }

  static String? get geminiApiKey {
    const envKey = String.fromEnvironment('GEMINI_API_KEY');
    if (envKey.isNotEmpty) return envKey;
    if (dotenv.isInitialized) {
      final key = dotenv.env['GEMINI_API_KEY'] ??
          dotenv.env['EXPO_PUBLIC_GEMINI_API_KEY'];
      if (key != null && key.isNotEmpty) return key;
    }
    return defaultGeminiApiKey.isNotEmpty ? defaultGeminiApiKey : null;
  }

  static bool get isSupabaseConfigured {
    final url = supabaseUrl;
    final key = supabaseAnonKey;
    return url.isNotEmpty &&
        !url.contains('placeholder') &&
        key.isNotEmpty &&
        !key.contains('placeholder');
  }
}
