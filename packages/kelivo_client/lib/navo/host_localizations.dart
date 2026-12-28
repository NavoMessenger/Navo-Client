// Navo translations for common actions and AI navigation. Inherit English
// for advanced strings that are missing from the embedded catalog.
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import '../l10n/app_localizations.dart';
import '../l10n/app_localizations_en.dart';

class NavoAiDelegate extends LocalizationsDelegate<AppLocalizations> {
  const NavoAiDelegate();
  static const languages = ['ja', 'fr', 'es', 'de'];

  @override
  bool isSupported(Locale locale) => languages.contains(locale.languageCode);
  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture(_HostStrings(locale.languageCode));
  @override
  bool shouldReload(NavoAiDelegate old) => false;
}

class _HostStrings extends AppLocalizationsEn {
  _HostStrings(String code)
    : _index = NavoAiDelegate.languages.indexOf(code),
      super(code);
  final int _index;
  @override
  String get miniMapTooltip => const [
    '会話マップ',
    'Plan de discussion',
    'Mapa del chat',
    'Chatübersicht',
  ][_index];
  @override
  String get toolPermissionTitle =>
      const ['権限', 'Autorisations', 'Permisos', 'Berechtigungen'][_index];
  @override
  String get modelDetailSheetAdvancedTab =>
      const ['詳細設定', 'Réglages avancés', 'Avanzado', 'Erweitert'][_index];
  @override
  String get statsPagePurposeTranslate =>
      const ['翻訳', 'Traduire', 'Traducir', 'Übersetzen'][_index];
  @override
  String get toolPermissionScopeThisChat => const [
    'このチャットのみ',
    'Cette discussion uniquement',
    'Solo este chat',
    'Nur dieser Chat',
  ][_index];
  @override
  String get hotkeySwitchModel => const [
    'モデルを切り替える',
    'Changer de modèle',
    'Cambiar modelo',
    'Modell wechseln',
  ][_index];
  @override
  String get temporaryChatToggleTooltip => const [
    '一時チャットの切り替え',
    'Discussion temporaire',
    'Chat temporal',
    'Temporärer Chat',
  ][_index];
  @override
  String get oauthLogin =>
      const ['ログイン', 'Connexion', 'Acceder', 'Anmelden'][_index];
  @override
  String get oauthAccountsTab => const [
    'アカウントでログイン',
    'Connexion au compte',
    'Acceder con una cuenta',
    'Konto anmelden',
  ][_index];

  @override
  String get settingsPageBackButton =>
      const ['戻る', 'Retour', 'Volver', 'Zurück'][_index];
  @override
  String get mcpPageBackTooltip => settingsPageBackButton;
  @override
  String get defaultModelPageBackTooltip => settingsPageBackButton;
  @override
  String get searchServicesPageBackTooltip => settingsPageBackButton;
  @override
  String get ttsServicesPageBackButton => settingsPageBackButton;
  @override
  String get quickPhraseBackTooltip => settingsPageBackButton;
  @override
  String get instructionInjectionBackTooltip => settingsPageBackButton;
  @override
  String get workspacePreviewBack => settingsPageBackButton;
  @override
  String get browserBack => settingsPageBackButton;
  @override
  String get browserActionBack => settingsPageBackButton;
  @override
  String get settingsPageTitle =>
      const ['設定', 'Réglages', 'Ajustes', 'Einstellungen'][_index];
  @override
  String get desktopNavSettingsTooltip => settingsPageTitle;
  @override
  String get sideDrawerSettings => settingsPageTitle;
  @override
  String get workspacesSettings => settingsPageTitle;
  @override
  String get settingsPageGeneralSection =>
      const ['一般', 'Général', 'General', 'Allgemein'][_index];
  @override
  String get compressionGeneral => settingsPageGeneralSection;
  @override
  String get settingsPageDarkMode =>
      const ['ダーク', 'Sombre', 'Oscuro', 'Dunkel'][_index];
  @override
  String get messageStyleSettingsPageDark => settingsPageDarkMode;
  @override
  String get settingsPageLightMode =>
      const ['ライト', 'Clair', 'Claro', 'Hell'][_index];
  @override
  String get messageStyleSettingsPageLight => settingsPageLightMode;
  @override
  String get settingsPageSystemMode =>
      const ['システム', 'Système', 'Sistema', 'System'][_index];
  @override
  String get aboutPageSystem => settingsPageSystemMode;
  @override
  String get asrServicesSystemTitle => settingsPageSystemMode;
  @override
  String get settingsPageColorMode =>
      const ['外観', 'Apparence', 'Apariencia', 'Farbschema'][_index];
  @override
  String get settingsPageDisplay =>
      const ['環境設定', 'Préférences', 'Preferencias', 'Präferenzen'][_index];
  @override
  String get settingsPageAssistant =>
      const ['アシスタント', 'Assistant', 'Asistente', 'Assistent'][_index];
  @override
  String get statsPageAssistantColumn => settingsPageAssistant;
  @override
  String get assistantEditPageTitle => settingsPageAssistant;
  @override
  String get assistantRegexScopeAssistant => settingsPageAssistant;
  @override
  String get messageExportSheetAssistant => settingsPageAssistant;
  @override
  String get assistantEditPresetRoleAssistant => settingsPageAssistant;
  @override
  String get memoryFilterScopeAssistant => settingsPageAssistant;
  @override
  String get memoryUiAssistantLabel => settingsPageAssistant;
  @override
  String get worldBookInjectionRoleAssistant => settingsPageAssistant;
  @override
  String get memoryTraceScopeAssistant => settingsPageAssistant;
  @override
  String get memoryTraceFieldAssistant => settingsPageAssistant;
  @override
  String get messageStyleSettingsPageRoleAssistant => settingsPageAssistant;
  @override
  String get scheduledTasksAssistant => settingsPageAssistant;
  @override
  String get sidebarBlockAssistant => settingsPageAssistant;
  @override
  String get statsPageUnknownAssistant => const [
    '標準アシスタント',
    'Assistant par défaut',
    'Asistente predeterminado',
    'Standardassistent',
  ][_index];
  @override
  String get homePageDefaultAssistant => statsPageUnknownAssistant;
  @override
  String get assistantProviderDefaultAssistantName => statsPageUnknownAssistant;
  @override
  String get assistantSettingsPageTitle => const [
    'アシスタント設定',
    'Réglages de l’assistant',
    'Ajustes del asistente',
    'Assistent einrichten',
  ][_index];
  @override
  String get settingsPageModelsServicesSection => const [
    'モデルとサービス',
    'Modèles et services',
    'Modelos y servicios',
    'Modelle und Dienste',
  ][_index];
  @override
  String get settingsPageDefaultModel => const [
    '標準モデル',
    'Modèle par défaut',
    'Modelo predeterminado',
    'Standardmodell',
  ][_index];
  @override
  String get defaultModelPageTitle => settingsPageDefaultModel;
  @override
  String get settingsPageProviders =>
      const ['プロバイダー', 'Fournisseurs', 'Proveedores', 'Anbieter'][_index];
  @override
  String get backupPageProvidersLabel => settingsPageProviders;
  @override
  String get providersPageTitle => settingsPageProviders;
  @override
  String get settingsPageSearch =>
      const ['検索', 'Recherche', 'Buscar', 'Suche'][_index];
  @override
  String get chatHistoryPageSearchTooltip => settingsPageSearch;
  @override
  String get searchServiceEditorTestModeSearch => settingsPageSearch;
  @override
  String get toolSchemaSettingsGroupSearch => settingsPageSearch;
  @override
  String get scheduledTasksSearch => settingsPageSearch;
  @override
  String get settingsPageTts => const [
    '音声読み上げ',
    'Synthèse vocale',
    'Síntesis de voz',
    'Sprachausgabe',
  ][_index];
  @override
  String get ttsServicesPageTitle => const [
    '音声サービス',
    'Services vocaux',
    'Servicios de voz',
    'Sprachdienste',
  ][_index];
  @override
  String get backupPageSearchServicesLabel => const [
    '検索サービス',
    'Services de recherche',
    'Servicios de búsqueda',
    'Suchdienste',
  ][_index];
  @override
  String get searchServicesPageTitle => backupPageSearchServicesLabel;
  @override
  String get settingsPageQuickPhrase => const [
    '定型文',
    'Réponses rapides',
    'Frases rápidas',
    'Textbausteine',
  ][_index];
  @override
  String get assistantEditPageQuickPhraseTab => settingsPageQuickPhrase;
  @override
  String get quickPhraseGlobalTitle => settingsPageQuickPhrase;
  @override
  String get quickPhraseMenuTitle => settingsPageQuickPhrase;
  @override
  String get chatInputBarQuickPhraseTooltip => settingsPageQuickPhrase;
  @override
  String get settingsPageInstructionInjection =>
      const ['指示の追加', 'Instructions', 'Instrucciones', 'Anweisungen'][_index];
  @override
  String get instructionInjectionTitle => settingsPageInstructionInjection;
  @override
  String get settingsPageDataSection =>
      const ['データ', 'Données', 'Datos', 'Daten'][_index];
  @override
  String get genuiViewData => settingsPageDataSection;
  @override
  String get settingsPageBackup =>
      const ['バックアップ', 'Sauvegarde', 'Copia de seguridad', 'Sicherung'][_index];
  @override
  String get backupPageBackup => settingsPageBackup;
  @override
  String get migrationStepBackup => settingsPageBackup;
  @override
  String get backupPageTitle => const [
    'バックアップと復元',
    'Sauvegarde et restauration',
    'Copia y restauración',
    'Sichern und wiederherstellen',
  ][_index];
  @override
  String get settingsPageChatStorage => const [
    'チャットのストレージ',
    'Stockage des discussions',
    'Almacenamiento de chats',
    'Chatspeicher',
  ][_index];
  @override
  String get settingsPageCalculating => const [
    '計算中…',
    'Calcul en cours…',
    'Calculando…',
    'Wird berechnet…',
  ][_index];
  @override
  String get settingsPageAboutSection =>
      const ['このアプリについて', 'À propos', 'Acerca de', 'Über'][_index];
  @override
  String get settingsPageAbout => settingsPageAboutSection;
  @override
  String get settingsPageStatistics =>
      const ['統計', 'Statistiques', 'Estadísticas', 'Statistiken'][_index];
  @override
  String get statsPageTitle => settingsPageStatistics;
  @override
  String get settingsPageDocs =>
      const ['使い方', 'Documentation', 'Documentación', 'Anleitung'][_index];
  @override
  String get storageSpaceCategoryLogs =>
      const ['ログ', 'Journaux', 'Registros', 'Protokolle'][_index];
  @override
  String get settingsPageLogs => storageSpaceCategoryLogs;
  @override
  String get settingsPageShare =>
      const ['共有', 'Partager', 'Compartir', 'Teilen'][_index];
  @override
  String get messageMoreSheetShare => settingsPageShare;
  @override
  String get providerDetailPageShareTooltip => settingsPageShare;
  @override
  String get shareProviderSheetShareButton => settingsPageShare;
  @override
  String get desktopProviderContextMenuShare => settingsPageShare;
  @override
  String get providersPageExportShareButton => settingsPageShare;
  @override
  String get workspacePreviewShare => settingsPageShare;
  @override
  String get workspaceFilesShare => settingsPageShare;
  @override
  String get creationShare => settingsPageShare;
  @override
  String get chatServiceDefaultConversationTitle => const [
    '新しいチャット',
    'Nouvelle discussion',
    'Nuevo chat',
    'Neuer Chat',
  ][_index];
  @override
  String get messageExportSheetDefaultTitle =>
      chatServiceDefaultConversationTitle;
  @override
  String get titleForLocale => chatServiceDefaultConversationTitle;
  @override
  String get scheduledTasksNewChat => chatServiceDefaultConversationTitle;
  @override
  String get temporaryChatTitle => const [
    '一時チャット',
    'Discussion temporaire',
    'Chat temporal',
    'Temporärer Chat',
  ][_index];
  @override
  String get chatInputBarHint => const [
    'AI にメッセージを入力',
    'Écrire à l’IA',
    'Escribe a la IA',
    'Nachricht an die KI',
  ][_index];
  @override
  String get settingsPageNetworkProxy =>
      const ['プロキシ', 'Proxy réseau', 'Proxy de red', 'Netzwerkproxy'][_index];
  @override
  String get oauthNetwork => settingsPageNetworkProxy;
  @override
  String get contextLogSourceWorldBook =>
      const ['世界設定', 'Univers', 'Libro de mundo', 'Weltbuch'][_index];
  @override
  String get settingsPageWorldBook => contextLogSourceWorldBook;
  @override
  String get worldBookTitle => contextLogSourceWorldBook;
  @override
  String get contextUsageBucketMemory =>
      const ['メモリ', 'Mémoire', 'Memoria', 'Gedächtnis'][_index];
  @override
  String get assistantEditPageMemoryTab => contextUsageBucketMemory;
  @override
  String get assistantEditMemoryDialogTitle => contextUsageBucketMemory;
  @override
  String get settingsPageMemory => contextUsageBucketMemory;
  @override
  String get memorySettingsPageTitle => contextUsageBucketMemory;
  @override
  String get toolSchemaSettingsGroupMemory => contextUsageBucketMemory;
  @override
  String get statsPagePurposeMemory => contextUsageBucketMemory;
  @override
  String get toolSchemaSettingsPageTitle => const [
    'ツールの説明',
    'Description des outils',
    'Descripción de herramientas',
    'Werkzeugbeschreibungen',
  ][_index];
  @override
  String get settingsPageWorkspace => const [
    '作業スペースと環境',
    'Espace et environnement',
    'Espacio y entorno',
    'Arbeitsbereich und Umgebung',
  ][_index];
  @override
  String get contextUsageBucketWorkspace => const [
    '作業スペース',
    'Espace de travail',
    'Espacio de trabajo',
    'Arbeitsbereich',
  ][_index];
  @override
  String get workspaceFilesTabWorkspace => contextUsageBucketWorkspace;
  @override
  String get workspaceDeskMenuWorkspace => contextUsageBucketWorkspace;
  @override
  String get workspaceDeskBarTitle => contextUsageBucketWorkspace;
  @override
  String get workspaceEntryTooltip => contextUsageBucketWorkspace;
  @override
  String get backupPageSkillsLabel =>
      const ['スキル', 'Compétences', 'Habilidades', 'Skills'][_index];
  @override
  String get contextUsageBucketSkills => backupPageSkillsLabel;
  @override
  String get skillsTitle => backupPageSkillsLabel;
  @override
  String get skillsTab => backupPageSkillsLabel;
  @override
  String get workspaceDeskMenuSkills => backupPageSkillsLabel;
  @override
  String get workspaceEntrySessionSkills => backupPageSkillsLabel;
  @override
  String get settingsPageSkills => backupPageSkillsLabel;
  @override
  String get storageSpaceCategorySkills => backupPageSkillsLabel;
  @override
  String get scheduledTasksTitle => const [
    '定期タスク',
    'Tâches planifiées',
    'Tareas programadas',
    'Geplante Aufgaben',
  ][_index];
  @override
  String get statsPagePurposeScheduled => scheduledTasksTitle;
  @override
  String get chatArchiveTitle => const [
    'アーカイブ',
    'Discussions archivées',
    'Chats archivados',
    'Archivierte Chats',
  ][_index];
  @override
  String get bottomToolsSheetCamera =>
      const ['カメラ', 'Appareil photo', 'Cámara', 'Kamera'][_index];
  @override
  String get bottomToolsSheetPhotos =>
      const ['写真', 'Photos', 'Fotos', 'Fotos'][_index];
  @override
  String get bottomToolsSheetUpload =>
      const ['アップロード', 'Importer', 'Subir', 'Hochladen'][_index];
  @override
  String get assistantRegexSaveAction =>
      const ['保存', 'Enregistrer', 'Guardar', 'Speichern'][_index];
  @override
  String get assistantEditEmojiDialogSave => assistantRegexSaveAction;
  @override
  String get assistantEditImageUrlDialogSave => assistantRegexSaveAction;
  @override
  String get assistantEditQQAvatarDialogSave => assistantRegexSaveAction;
  @override
  String get multiKeyPageSave => assistantRegexSaveAction;
  @override
  String get assistantSettingsAddSheetSave => assistantRegexSaveAction;
  @override
  String get backupPageSave => assistantRegexSaveAction;
  @override
  String get messageEditPageSave => assistantRegexSaveAction;
  @override
  String get bottomToolsSheetSave => assistantRegexSaveAction;
  @override
  String get sideDrawerSave => assistantRegexSaveAction;
  @override
  String get mcpServerEditSheetSave => assistantRegexSaveAction;
  @override
  String get defaultModelPageSave => assistantRegexSaveAction;
  @override
  String get providerDetailPageSaveButton => assistantRegexSaveAction;
  @override
  String get searchServicesEditDialogSave => assistantRegexSaveAction;
  @override
  String get customThemeSave => assistantRegexSaveAction;
  @override
  String get asrServicesSaveAction => assistantRegexSaveAction;
  @override
  String get ttsServicesDialogSaveButton => assistantRegexSaveAction;
  @override
  String get quickPhraseSaveButton => assistantRegexSaveAction;
  @override
  String get memoryPromptEditSave => assistantRegexSaveAction;
  @override
  String get userProfileSave => assistantRegexSaveAction;
  @override
  String get worldBookSave => assistantRegexSaveAction;
  @override
  String get workspaceFilesSave => assistantRegexSaveAction;
  @override
  String get skillsSave => assistantRegexSaveAction;
  @override
  String get terminalSave => assistantRegexSaveAction;
  @override
  String get scheduledTasksSave => assistantRegexSaveAction;
  @override
  String get browserSave => assistantRegexSaveAction;
  @override
  String get contextImpactSave => assistantRegexSaveAction;
  @override
  String get workspaceEnvNativeShellSave => assistantRegexSaveAction;
  @override
  String get settingsSearchCancel =>
      const ['キャンセル', 'Annuler', 'Cancelar', 'Abbrechen'][_index];
  @override
  String get statsPageCustomRangeCancel => settingsSearchCancel;
  @override
  String get assistantTagsCreateDialogCancel => settingsSearchCancel;
  @override
  String get assistantTagsDeleteConfirmCancel => settingsSearchCancel;
  @override
  String get homePageCancel => settingsSearchCancel;
  @override
  String get assistantRegexCancelButton => settingsSearchCancel;
  @override
  String get assistantEditEmojiDialogCancel => settingsSearchCancel;
  @override
  String get assistantEditImageUrlDialogCancel => settingsSearchCancel;
  @override
  String get assistantEditQQAvatarDialogCancel => settingsSearchCancel;
  @override
  String get multiKeyPageCancel => settingsSearchCancel;
  @override
  String get assistantSettingsAddSheetCancel => settingsSearchCancel;
  @override
  String get assistantSettingsDeleteDialogCancel => settingsSearchCancel;
  @override
  String get startupRecoveryResetDialogCancel => settingsSearchCancel;
  @override
  String get backupPageCancel => settingsSearchCancel;
  @override
  String get backupPageForwardCompatCancel => settingsSearchCancel;
  @override
  String get backupProgressCancel => settingsSearchCancel;
  @override
  String get chatHistoryPageCancel => settingsSearchCancel;
  @override
  String get chatMessageWidgetRegenerateConfirmCancel => settingsSearchCancel;
  @override
  String get sideDrawerCancel => settingsSearchCancel;
  @override
  String get mcpPageCancel => settingsSearchCancel;
  @override
  String get mcpServerEditSheetCancel => settingsSearchCancel;
  @override
  String get modelDetailSheetCancelButton => settingsSearchCancel;
  @override
  String get providerDetailPageCancelButton => settingsSearchCancel;
  @override
  String get providerGroupsCreateDialogCancel => settingsSearchCancel;
  @override
  String get providerGroupsDeleteConfirmCancel => settingsSearchCancel;
  @override
  String get addProviderSheetCancelButton => settingsSearchCancel;
  @override
  String get importProviderSheetCancelButton => settingsSearchCancel;
  @override
  String get searchServicesAddDialogCancel => settingsSearchCancel;
  @override
  String get searchServicesEditDialogCancel => settingsSearchCancel;
  @override
  String get customThemeCancel => settingsSearchCancel;
  @override
  String get asrServicesCancelAction => settingsSearchCancel;
  @override
  String get ttsServicesDialogCancelButton => settingsSearchCancel;
  @override
  String get quickPhraseCancelButton => settingsSearchCancel;
  @override
  String get worldBookCancel => settingsSearchCancel;
  @override
  String get migrationSkipDialogCancel => settingsSearchCancel;
  @override
  String get memoryTraceCancel => settingsSearchCancel;
  @override
  String get messageStyleSettingsPageCancel => settingsSearchCancel;
  @override
  String get toolSchemaSettingsCancel => settingsSearchCancel;
  @override
  String get workspaceFilesCancel => settingsSearchCancel;
  @override
  String get workspaceToolCancel => settingsSearchCancel;
  @override
  String get workspaceEnvCancel => settingsSearchCancel;
  @override
  String get skillsCancel => settingsSearchCancel;
  @override
  String get terminalCancel => settingsSearchCancel;
  @override
  String get scheduledTasksCancel => settingsSearchCancel;
  @override
  String get browserCancel => settingsSearchCancel;
  @override
  String get imageEditorCancel => settingsSearchCancel;
  @override
  String get conversationSearchCancel => settingsSearchCancel;
  @override
  String get mcpPageClose =>
      const ['閉じる', 'Fermer', 'Cerrar', 'Schließen'][_index];
  @override
  String get ttsServicesCloseButton => mcpPageClose;
  @override
  String get workspaceFilesClose => mcpPageClose;
  @override
  String get workspaceToolClose => mcpPageClose;
  @override
  String get terminalClose => mcpPageClose;
  @override
  String get commonClose => mcpPageClose;
  @override
  String get statsPageClose => mcpPageClose;
  @override
  String get conversationSearchKeyClose => mcpPageClose;
  @override
  String get modelDetailSheetConfirmButton =>
      const ['確認', 'Confirmer', 'Confirmar', 'Bestätigen'][_index];
  @override
  String get workspaceFilesConfirm => modelDetailSheetConfirmButton;
  @override
  String get terminalConfirm => modelDetailSheetConfirmButton;
  @override
  String get homePageDone => const ['完了', 'Terminé', 'Listo', 'Fertig'][_index];
  @override
  String get searchServicesPageDone => homePageDone;
  @override
  String get ttsServicesPageDoneButton => homePageDone;
  @override
  String get legacyMemoryMigrationClose => homePageDone;
  @override
  String get migrationStepComplete => homePageDone;
  @override
  String get workspaceToolCompleted => homePageDone;
  @override
  String get browserDone => homePageDone;
  @override
  String get contextDone => homePageDone;
  @override
  String get worldBookSelectionDone => homePageDone;
  @override
  String get imageEditorDone => homePageDone;
  @override
  String get assistantTagsDeleteButton =>
      const ['削除', 'Supprimer', 'Eliminar', 'Löschen'][_index];
  @override
  String get assistantTagsDeleteConfirmOk => assistantTagsDeleteButton;
  @override
  String get homePageDelete => assistantTagsDeleteButton;
  @override
  String get assistantRegexDeleteButton => assistantTagsDeleteButton;
  @override
  String get assistantEditDeleteTooltip => assistantTagsDeleteButton;
  @override
  String get multiKeyPageDelete => assistantTagsDeleteButton;
  @override
  String get assistantSettingsDeleteButton => assistantTagsDeleteButton;
  @override
  String get assistantSettingsDeleteDialogConfirm => assistantTagsDeleteButton;
  @override
  String get backupPageDeleteTooltip => assistantTagsDeleteButton;
  @override
  String get chatHistoryPageDelete => assistantTagsDeleteButton;
  @override
  String get sideDrawerMenuDelete => assistantTagsDeleteButton;
  @override
  String get sideDrawerSelectionDelete => assistantTagsDeleteButton;
  @override
  String get mcpPageDelete => assistantTagsDeleteButton;
  @override
  String get providerDetailPageDeleteButton => assistantTagsDeleteButton;
  @override
  String get providerDetailPageDeleteModelButton => assistantTagsDeleteButton;
  @override
  String get providerDetailPageDeleteText => assistantTagsDeleteButton;
  @override
  String get providerGroupsDeleteConfirmOk => assistantTagsDeleteButton;
  @override
  String get searchServiceEditorDeleteConfirm => assistantTagsDeleteButton;
  @override
  String get customThemeDelete => assistantTagsDeleteButton;
  @override
  String get asrServicesDeleteAction => assistantTagsDeleteButton;
  @override
  String get ttsServicesPageDeleteTooltip => assistantTagsDeleteButton;
  @override
  String get quickPhraseDeleteButton => assistantTagsDeleteButton;
  @override
  String get providersPageDeleteAction => assistantTagsDeleteButton;
  @override
  String get providerDetailPageDeleteSelectedModelsButton =>
      assistantTagsDeleteButton;
  @override
  String get memoryEntryActionDelete => assistantTagsDeleteButton;
  @override
  String get worldBookDelete => assistantTagsDeleteButton;
  @override
  String get localSnapshotActionDelete => assistantTagsDeleteButton;
  @override
  String get workspaceFilesDelete => assistantTagsDeleteButton;
  @override
  String get skillsDelete => assistantTagsDeleteButton;
  @override
  String get browserDelete => assistantTagsDeleteButton;
  @override
  String get assistantSettingsCopyButton =>
      const ['コピー', 'Copier', 'Copiar', 'Kopieren'][_index];
  @override
  String get assistantSettingsCopySuffix => assistantSettingsCopyButton;
  @override
  String get sideDrawerMenuCopy => assistantSettingsCopyButton;
  @override
  String get shareProviderSheetCopyButton => assistantSettingsCopyButton;
  @override
  String get customThemeCopyAction => assistantSettingsCopyButton;
  @override
  String get providersPageExportCopyButton => assistantSettingsCopyButton;
  @override
  String get legacyMemoryCopy => assistantSettingsCopyButton;
  @override
  String get memoryTraceCopyAction => assistantSettingsCopyButton;
  @override
  String get terminalCopy => assistantSettingsCopyButton;
  @override
  String get workspacePreviewCopy => assistantSettingsCopyButton;
  @override
  String get workspaceToolCopy => assistantSettingsCopyButton;
  @override
  String get messageFavoritesCopy => assistantSettingsCopyButton;
  @override
  String get multiKeyPageEdit =>
      const ['編集', 'Modifier', 'Editar', 'Bearbeiten'][_index];
  @override
  String get assistantSettingsEditButton => multiKeyPageEdit;
  @override
  String get messageMoreSheetEdit => multiKeyPageEdit;
  @override
  String get providerDetailPageEditTooltip => multiKeyPageEdit;
  @override
  String get searchServicesPageEdit => multiKeyPageEdit;
  @override
  String get searchServicesEditDialogEdit => multiKeyPageEdit;
  @override
  String get asrServicesEditAction => multiKeyPageEdit;
  @override
  String get quickPhraseEditButton => multiKeyPageEdit;
  @override
  String get memoryEntryActionEdit => multiKeyPageEdit;
  @override
  String get workspacePreviewEdit => multiKeyPageEdit;
  @override
  String get skillsEdit => multiKeyPageEdit;
  @override
  String get imageViewerPageEditButton => multiKeyPageEdit;
  @override
  String get assistantTagsCreateButton =>
      const ['作成', 'Créer', 'Crear', 'Erstellen'][_index];
  @override
  String get assistantTagsCreateDialogOk => assistantTagsCreateButton;
  @override
  String get providerGroupsCreateDialogOk => assistantTagsCreateButton;
  @override
  String get workspaceFilesCreate => assistantTagsCreateButton;
  @override
  String get workspacesCreate => assistantTagsCreateButton;
  @override
  String get workspaceMgmtCreate => assistantTagsCreateButton;
  @override
  String get creationTitle => assistantTagsCreateButton;
  @override
  String get creationRecentCreation => assistantTagsCreateButton;
  @override
  String get storageSpaceCategoryFiles =>
      const ['ファイル', 'Fichiers', 'Archivos', 'Dateien'][_index];
  @override
  String get workspaceEntryFiles => storageSpaceCategoryFiles;
  @override
  String get sidePanelFiles => storageSpaceCategoryFiles;
  @override
  String get chatInputBarToolsTooltip =>
      const ['ツール', 'Outils', 'Herramientas', 'Werkzeuge'][_index];
  @override
  String get mcpServerEditSheetTabTools => chatInputBarToolsTooltip;
  @override
  String get modelDetailSheetToolsAbility => chatInputBarToolsTooltip;
  @override
  String get workspaceToolsTitle => chatInputBarToolsTooltip;
  @override
  String get desktopNavTranslateTooltip =>
      const ['翻訳', 'Traduire', 'Traducir', 'Übersetzen'][_index];
  @override
  String get chatMessageWidgetTranslateTooltip => desktopNavTranslateTooltip;
  @override
  String get selectionTranslate => desktopNavTranslateTooltip;
  @override
  String get sideDrawerDateToday =>
      const ['今日', 'Aujourd’hui', 'Hoy', 'Heute'][_index];
  @override
  String get browserToday => sideDrawerDateToday;
  @override
  String get statsPageRangeToday => sideDrawerDateToday;
  @override
  String get memoryTraceSectionOverview =>
      const ['概要', 'Aperçu', 'Resumen', 'Übersicht'][_index];
  @override
  String get statsPageTabOverview => memoryTraceSectionOverview;
  @override
  String get statsPageModelColumn =>
      const ['モデル', 'Modèle', 'Modelo', 'Modell'][_index];
  @override
  String get compressContextModelLabel => statsPageModelColumn;
  @override
  String get searchServicesDialogModel => statsPageModelColumn;
  @override
  String get asrServicesModelLabel => statsPageModelColumn;
  @override
  String get asrServicesChooseModelTitle => statsPageModelColumn;
  @override
  String get ttsServicesFieldModelLabel => statsPageModelColumn;
  @override
  String get scheduledTasksModel => statsPageModelColumn;
  @override
  String get sideDrawerHistory =>
      const ['履歴', 'Historique', 'Historial', 'Verlauf'][_index];
  @override
  String get browserHistory => sideDrawerHistory;
  @override
  String get statsPageRequestBackfilled => sideDrawerHistory;
  @override
  String get assistantRegexAddAction =>
      const ['追加', 'Ajouter', 'Añadir', 'Hinzufügen'][_index];
  @override
  String get multiKeyPageAdd => assistantRegexAddAction;
  @override
  String get chatInputBarMoreTooltip => assistantRegexAddAction;
  @override
  String get modelDetailSheetAddButton => assistantRegexAddAction;
  @override
  String get providersPageAddTooltip => assistantRegexAddAction;
  @override
  String get addProviderSheetAddButton => assistantRegexAddAction;
  @override
  String get searchServicesAddDialogAdd => assistantRegexAddAction;
  @override
  String get searchApiKeysPageAdd => assistantRegexAddAction;
  @override
  String get ttsServicesPageAddTooltip => assistantRegexAddAction;
  @override
  String get asrServicesAddAction => assistantRegexAddAction;
  @override
  String get ttsServicesDialogAddButton => assistantRegexAddAction;
  @override
  String get autoRetryAddHint => assistantRegexAddAction;
  @override
  String get genuiMergeConfirm => assistantRegexAddAction;
  @override
  String get translationLanguageManagerAddAction => assistantRegexAddAction;
  @override
  String get assistantCopyRetry =>
      const ['再試行', 'Réessayer', 'Reintentar', 'Erneut versuchen'][_index];
  @override
  String get legacyMemoryMigrationRetry => assistantCopyRetry;
  @override
  String get workspaceFilesRetry => assistantCopyRetry;
  @override
  String get workspaceEnvRetry => assistantCopyRetry;
  @override
  String get workspacePreviewRetry => assistantCopyRetry;
  @override
  String get compressTaskRetry => assistantCopyRetry;
  @override
  String get dataDirectoryRetry => assistantCopyRetry;
  @override
  String get retry => assistantCopyRetry;
  @override
  String get imageEditorRetry => assistantCopyRetry;
  @override
  String get mcpServerEditSheetStdioEnvNameLabel =>
      const ['名前', 'Nom', 'Nombre', 'Name'][_index];
  @override
  String get mcpServerEditSheetNameLabel => mcpServerEditSheetStdioEnvNameLabel;
  @override
  String get providerDetailPageNameLabel => mcpServerEditSheetStdioEnvNameLabel;
  @override
  String get addProviderSheetNameLabel => mcpServerEditSheetStdioEnvNameLabel;
  @override
  String get asrServicesNameLabel => mcpServerEditSheetStdioEnvNameLabel;
  @override
  String get ttsServicesFieldNameLabel => mcpServerEditSheetStdioEnvNameLabel;
  @override
  String get instructionInjectionNameLabel =>
      mcpServerEditSheetStdioEnvNameLabel;
  @override
  String get worldBookNameLabel => mcpServerEditSheetStdioEnvNameLabel;
  @override
  String get workspacePreviewFileName => mcpServerEditSheetStdioEnvNameLabel;
  @override
  String get workspaceFilesSortName => mcpServerEditSheetStdioEnvNameLabel;
  @override
  String get workspaceFilesNameLabel => mcpServerEditSheetStdioEnvNameLabel;
  @override
  String get workspacesNameLabel => mcpServerEditSheetStdioEnvNameLabel;
  @override
  String get terminalNameLabel => mcpServerEditSheetStdioEnvNameLabel;
  @override
  String get workspaceEnvVariableName => mcpServerEditSheetStdioEnvNameLabel;
  @override
  String get scheduledTasksName => mcpServerEditSheetStdioEnvNameLabel;
  @override
  String get compressionTemplateName => mcpServerEditSheetStdioEnvNameLabel;
}
