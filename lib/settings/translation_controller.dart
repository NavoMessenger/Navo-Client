//
//  translation_controller.dart
//
//  Persisted message translation preferences.
//

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class TranslationLanguage {
  const TranslationLanguage(this.code, this.label);

  final String code;
  final String label;
}

enum TranslationProvider {
  tdlib('tdlib', AppStringKeys.translationTelegram),
  iosSystem('ios_system', AppStringKeys.translationSystem),
  androidMlKit('android_mlkit', AppStringKeys.translationMlKitLocal),
  myMemory('my_memory', 'MyMemory'),
  lingva('lingva', 'Lingva'),
  libreTranslate('libre_translate', 'LibreTranslate');

  const TranslationProvider(this.storageValue, this.label);

  final String storageValue;
  final String label;
  bool get isNative =>
      this == TranslationProvider.iosSystem ||
      this == TranslationProvider.androidMlKit;

  static const selectableProviders = <TranslationProvider>[
    tdlib,
    iosSystem,
    androidMlKit,
    myMemory,
    lingva,
    libreTranslate,
  ];

  static TranslationProvider fromStorage(String? value) {
    if (value == 'native_on_device') return tdlib;
    return selectableProviders.firstWhere(
      (provider) => provider.storageValue == value,
      orElse: () => tdlib,
    );
  }
}

class TranslationController extends ChangeNotifier {
  TranslationController(this._prefs)
    : _enabled = _prefs.getBool(_enabledKey) ?? true,
      // 默认关闭：自动翻译可能改变气泡高度，需要用户主动开启。
      _autoTranslateEnabled = _prefs.getBool(_autoTranslateKey) ?? false,
      _skipLanguages = _readSkipLanguages(_prefs),
      _provider = TranslationProvider.fromStorage(
        _prefs.getString(_providerKey),
      ),
      _targetLanguageCode = _normalizeTargetLanguage(
        _prefs.getString(_targetLanguageKey),
      ),
      _lingvaEndpoint =
          _prefs.getString(_lingvaEndpointKey) ?? defaultLingvaEndpoint,
      _libreTranslateEndpoint =
          _prefs.getString(_libreTranslateEndpointKey) ?? '',
      _libreTranslateApiKey = _prefs.getString(_libreTranslateApiKeyKey) ?? '';

  static const _enabledKey = 'translation.enabled';
  static const _autoTranslateKey = 'translation.autoTranslate';
  static const _skipLanguagesKey = 'translation.skipLanguages';
  static const _providerKey = 'translation.provider';
  static const _targetLanguageKey = 'translation.targetLanguage';
  static const _lingvaEndpointKey = 'translation.lingvaEndpoint';
  static const _libreTranslateEndpointKey =
      'translation.libreTranslateEndpoint';
  static const _libreTranslateApiKeyKey = 'translation.libreTranslateApiKey';

  static const defaultLingvaEndpoint = 'https://lingva.ml';

  static const targetLanguages = <TranslationLanguage>[
    TranslationLanguage('zh-Hans', AppStringKeys.appLocaleSimplifiedChinese),
    TranslationLanguage('zh-Hant', AppStringKeys.appLocaleTraditionalChinese),
    TranslationLanguage('en', AppStringKeys.appLocaleEnglish),
    TranslationLanguage('ja', AppStringKeys.appLocaleJapanese),
    TranslationLanguage('ko', AppStringKeys.appLocaleKorean),
    TranslationLanguage('fr', AppStringKeys.appLocaleFrench),
    TranslationLanguage('de', AppStringKeys.appLocaleGerman),
    TranslationLanguage('es', AppStringKeys.appLocaleSpanish),
    TranslationLanguage('ru', AppStringKeys.appLocaleRussian),
    TranslationLanguage('ar', AppStringKeys.appLocaleArabic),
    TranslationLanguage('pt', AppStringKeys.appLocalePortuguese),
    TranslationLanguage('it', AppStringKeys.appLocaleItalian),
    TranslationLanguage('tr', AppStringKeys.appLocaleTurkish),
    TranslationLanguage('vi', AppStringKeys.appLocaleVietnamese),
    TranslationLanguage('th', AppStringKeys.appLocaleThai),
    TranslationLanguage('id', AppStringKeys.appLocaleIndonesian),
    TranslationLanguage('ms', AppStringKeys.appLocaleMalay),
    TranslationLanguage('hi', AppStringKeys.appLocaleHindi),
    TranslationLanguage('uk', AppStringKeys.appLocaleUkrainian),
  ];

  final SharedPreferences _prefs;
  bool _enabled;
  bool _autoTranslateEnabled;
  Set<String> _skipLanguages;
  TranslationProvider _provider;
  String _targetLanguageCode;
  String _lingvaEndpoint;
  String _libreTranslateEndpoint;
  String _libreTranslateApiKey;

  bool get enabled => _enabled;
  bool get autoTranslateEnabled => _autoTranslateEnabled;
  Set<String> get skipLanguages => Set.unmodifiable(_skipLanguages);
  TranslationProvider get provider => _provider;
  String get providerLabel => _provider.label;
  String get targetLanguageCode => _targetLanguageCode;
  String get lingvaEndpoint => _lingvaEndpoint;
  String get libreTranslateEndpoint => _libreTranslateEndpoint;
  String get libreTranslateApiKey => _libreTranslateApiKey;

  String get targetLanguageLabel => labelForTarget(_targetLanguageCode);

  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    _prefs.setBool(_enabledKey, value);
    // 联动：总开关关闭时自动翻译也随之关闭，避免“总开关已关、自动翻译
    // 仍开着”的状态；重新开启总开关后保持关闭，由用户手动再开。
    if (!value && _autoTranslateEnabled) {
      _autoTranslateEnabled = false;
      _prefs.setBool(_autoTranslateKey, false);
    }
    notifyListeners();
  }

  set autoTranslateEnabled(bool value) {
    if (_autoTranslateEnabled == value) return;
    _autoTranslateEnabled = value;
    _prefs.setBool(_autoTranslateKey, value);
    notifyListeners();
  }

  void setSkipLanguages(Set<String> value) {
    final normalized = value.map((l) => l.trim().toLowerCase()).toSet();
    if (setEquals(normalized, _skipLanguages)) return;
    _skipLanguages = normalized;
    _prefs.setString(_skipLanguagesKey, jsonEncode(normalized.toList()));
    notifyListeners();
  }

  static Set<String> _readSkipLanguages(SharedPreferences prefs) {
    final raw = prefs.getString(_skipLanguagesKey);
    if (raw == null || raw.isEmpty) return <String>{};
    try {
      final list = jsonDecode(raw);
      if (list is List) {
        return list
            .whereType<String>()
            .map((l) => l.trim().toLowerCase())
            .toSet();
      }
    } catch (_) {}
    return <String>{};
  }

  set provider(TranslationProvider value) {
    if (_provider == value) return;
    _provider = value;
    _prefs.setString(_providerKey, value.storageValue);
    notifyListeners();
  }

  set targetLanguageCode(String value) {
    value = _normalizeTargetLanguage(value);
    if (_targetLanguageCode == value) return;
    _targetLanguageCode = value;
    _prefs.setString(_targetLanguageKey, value);
    notifyListeners();
  }

  set lingvaEndpoint(String value) {
    final normalized = normalizeEndpoint(value);
    if (_lingvaEndpoint == normalized) return;
    _lingvaEndpoint = normalized;
    _prefs.setString(_lingvaEndpointKey, normalized);
    notifyListeners();
  }

  set libreTranslateEndpoint(String value) {
    final normalized = normalizeEndpoint(value);
    if (_libreTranslateEndpoint == normalized) return;
    _libreTranslateEndpoint = normalized;
    _prefs.setString(_libreTranslateEndpointKey, normalized);
    notifyListeners();
  }

  set libreTranslateApiKey(String value) {
    final normalized = value.trim();
    if (_libreTranslateApiKey == normalized) return;
    _libreTranslateApiKey = normalized;
    _prefs.setString(_libreTranslateApiKeyKey, normalized);
    notifyListeners();
  }

  static String labelForTarget(String code) => targetLanguages
      .firstWhere(
        (l) => l.code == _normalizeTargetLanguage(code),
        orElse: () => const TranslationLanguage(
          'zh-Hans',
          AppStringKeys.appLocaleSimplifiedChinese,
        ),
      )
      .label;

  static String _normalizeTargetLanguage(String? code) =>
      code == null || code.isEmpty || code == 'auto' ? 'zh-Hans' : code;

  static String? normalizeLanguageCode(String? code) {
    if (code == null || code.isEmpty) return null;
    final lower = code.toLowerCase();
    if (lower.startsWith('zh')) return 'zh';
    return lower.split('-').first;
  }

  static String normalizeEndpoint(String value) =>
      value.trim().replaceFirst(RegExp(r'/+$'), '');
}
