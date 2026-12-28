import 'package:flutter/widgets.dart';
import '../core/models/skill_record.dart';
import '../core/services/skills/skill.dart';

String _language(BuildContext context) {
  final locale = Localizations.localeOf(context);
  return locale.languageCode == 'zh' && locale.scriptCode == 'Hant'
      ? 'zh-Hant'
      : locale.languageCode;
}

// The protocol and the user's own skill names always keep their original IDs.
const _bundled = <String, List<String>>{
  'zh': ['技能创作', '创建或改进技能', '可视化', '生成交互图表和计算器'],
  'zh-Hant': ['技能創作', '建立或改進技能', '視覺化', '產生互動圖表和計算機'],
  'ja': ['スキル作成', 'スキルを作成・改善', '可視化', 'グラフや計算ツールを作成'],
  'ko': ['스킬 만들기', '스킬 생성 및 개선', '시각화', '대화형 차트와 계산기 만들기'],
  'en': [
    'Skill creator',
    'Create or improve a skill',
    'Visualize',
    'Build interactive charts and calculators',
  ],
  'fr': [
    'Création de compétences',
    'Créer ou améliorer une compétence',
    'Visualisation',
    'Graphiques et calculatrices interactifs',
  ],
  'es': [
    'Crear habilidades',
    'Crea o mejora una habilidad',
    'Visualización',
    'Gráficas y calculadoras interactivas',
  ],
  'de': [
    'Skill-Editor',
    'Skills erstellen und verbessern',
    'Visualisierung',
    'Interaktive Diagramme und Rechner',
  ],
};

extension NavoSkillLabels on Skill {
  String _label(BuildContext context, int i, String fallback) {
    if (record.source != SkillSource.bundled) return fallback;
    final labels = _bundled[_language(context)] ?? _bundled['en']!;
    return switch (name) {
      'skill-creator' => labels[i],
      'visualize' => labels[2 + i],
      _ => fallback,
    };
  }

  String titleFor(BuildContext context) => _label(context, 0, name);
  String summaryFor(BuildContext context) => _label(context, 1, description);
}

String navoLogNote(BuildContext context, bool allowed) {
  const notes = {
    'zh': ['日志可能含聊天内容。仅在本机记录，切换对话后自动关闭。', '请先打开普通对话。临时对话不记录日志。'],
    'zh-Hant': ['紀錄可能含聊天內容。僅儲存在本機，切換對話後自動關閉。', '請先開啟一般對話。臨時對話不記錄。'],
    'ja': [
      'ログには会話が含まれる場合があります。端末内に保存し、会話を切り替えると記録を停止します。',
      '通常の会話を開いてください。一時チャットは記録されません。',
    ],
    'ko': [
      '로그에 대화가 포함될 수 있습니다. 기기에만 저장하며 대화를 바꾸면 기록을 중지합니다.',
      '일반 대화를 여세요. 임시 대화는 기록하지 않습니다.',
    ],
    'en': [
      'Logs may contain chat content. Saved on this device only. Logging stops when you switch chats.',
      'Open a regular chat first. Temporary chats are never logged.',
    ],
    'fr': [
      'Les journaux locaux peuvent contenir des messages. Changer de discussion arrête la journalisation.',
      'Ouvrez une discussion normale. Les discussions temporaires sont exclues.',
    ],
    'es': [
      'Los registros locales pueden incluir mensajes. El registro se detiene al cambiar de chat.',
      'Abre un chat normal. Los chats temporales no se registran.',
    ],
    'de': [
      'Lokale Protokolle können Nachrichten enthalten. Beim Chatwechsel endet die Aufzeichnung.',
      'Öffne einen normalen Chat. Temporäre Chats werden nicht protokolliert.',
    ],
  };
  return (notes[_language(context)] ?? notes['en']!)[allowed ? 0 : 1];
}

String navoTaskNotificationsDetail(BuildContext context) {
  const details = {
    'zh': '其他对话中的任务完成或失败时提醒我。通知不显示对话内容。',
    'zh-Hant': '其他對話中的任務完成或失敗時通知我。通知不顯示對話內容。',
    'en':
        'Notify me when tasks in other chats finish or fail. Chat content stays hidden.',
    'ja': '他のチャットのタスクが完了または失敗したときに通知します。会話内容は表示しません。',
    'ko': '다른 대화의 작업이 완료되거나 실패하면 알립니다. 대화 내용은 표시하지 않습니다.',
    'fr':
        'Recevoir une alerte quand une tâche se termine ou échoue dans une autre discussion. Le contenu reste masqué.',
    'es':
        'Avisarme si una tarea de otro chat termina o falla. El contenido del chat se mantiene oculto.',
    'de':
        'Melde abgeschlossene und fehlgeschlagene Aufgaben in anderen Chats. Gesprächsinhalte bleiben verborgen.',
  };
  return details[_language(context)] ?? details['en']!;
}

String navoHealthDisclosure(BuildContext context, List<String> metrics) {
  const messages = {
    'zh': '允许本次读取以下健康摘要并发送给当前模型服务商吗？',
    'zh-Hant': '允許本次讀取以下健康摘要並傳送給目前的模型服務商嗎？',
    'en':
        'Read these health summaries and send them to the current model provider this time?',
    'ja': '今回、次の健康データの概要を読み取り、現在のモデル提供元に送信しますか？',
    'ko': '이번에 다음 건강 요약을 읽어 현재 모델 제공업체에 전송할까요?',
    'es':
        '¿Leer estos resúmenes de salud y enviarlos al proveedor del modelo solo esta vez?',
    'fr':
        'Lire ces résumés de santé et les envoyer au fournisseur du modèle pour cette demande ?',
    'de':
        'Diese Gesundheitsdaten einmalig zusammengefasst an den Modellanbieter senden?',
  };
  final lang = _language(context);
  final fields = metrics.join(
    lang.startsWith('zh') || lang == 'ja' ? '、' : ', ',
  );
  return '${messages[lang] ?? messages['en']}\n$fields';
}

String mobileScheduleDetail(BuildContext context) {
  const labels = {
    'zh': 'Navo 在应用运行时提前准备下一次结果，系统到点提醒。省电模式可能令提醒延迟。强制停止后，请重新打开应用以恢复计划。',
    'zh-Hant': 'Navo 在應用程式執行時提前準備下一次結果，由系統提醒。省電模式可能造成延遲。強制停止後請重新開啟應用程式。',
    'en': 'Navo prepares the next result while running. System reminders may be delayed by battery settings. Reopen Navo after a force stop to resume scheduling.',
    'ja': 'Navo は起動中に次回の結果を準備します。省電力設定により通知が遅れる場合があります。強制停止後はもう一度開いてください。',
    'de': 'Navo bereitet das nächste Ergebnis im laufenden Betrieb vor. Der Energiesparmodus kann Hinweise verzögern. Nach erzwungenem Beenden Navo erneut öffnen.',
    'fr': 'Navo prépare le prochain résultat pendant son exécution. Le mode économie d’énergie peut retarder les rappels. Après un arrêt forcé, rouvrez Navo.',
    'es': 'Navo prepara el próximo resultado mientras se ejecuta. El ahorro de batería puede retrasar los avisos. Vuelve a abrir Navo tras forzar el cierre.',
    'ko': 'Navo가 실행 중일 때 다음 결과를 준비합니다. 절전 모드에서는 알림이 늦어질 수 있습니다. 강제 종료 후 앱을 다시 여세요.',
  };
  return labels[_language(context)] ?? labels['en']!;
}
