import '../l10n/app_localizations.dart';
import '../tdlib/td_models.dart';

class LiveLocationStrings {
  const LiveLocationStrings(
    this.share,
    this.extend,
    this.sharing,
    this.pending,
    this.paused,
    this.untilStopped,
    this.disclosure,
    this.failed,
    this._minutes,
    this._hour,
    this._hours,
    this._remaining,
  );

  final String share,
      extend,
      sharing,
      pending,
      paused,
      untilStopped,
      disclosure,
      failed;
  final String _minutes, _hour, _hours, _remaining;
  String get stop => AppStrings.t(AppStringKeys.peerProfileActionStop);
  String get ended => AppStrings.t(AppStringKeys.navoLocationEnded);

  String duration(int seconds) {
    if (seconds == MessageLocation.forever) return untilStopped;
    if (seconds == 3600) return _hour;
    if (seconds % 3600 == 0 && seconds > 3600) {
      return _hours.replaceFirst('#', '${seconds ~/ 3600}');
    }
    return _minutes.replaceFirst('#', '${(seconds + 59) ~/ 60}');
  }

  String remaining(int seconds) => seconds <= 0
      ? ended
      : seconds == MessageLocation.forever
      ? untilStopped
      : _remaining.replaceFirst('#', duration(seconds));

  static LiveLocationStrings get current =>
      forLocale(AppStrings.currentLocaleKey);
  static LiveLocationStrings forLocale(String locale) => switch (locale) {
    'zhHans' => const LiveLocationStrings(
      '共享实时位置',
      '延长时长',
      '正在共享实时位置',
      '本机已停止，等待服务器确认',
      '定位已暂停',
      '直到手动停止',
      '将持续发送你的实际位置，切换账号或应用进入后台后仍会共享。系统休眠时可能暂停。',
      '无法更新实时位置，请检查定位权限和网络。',
      '# 分钟',
      '1 小时',
      '# 小时',
      '剩余 #',
    ),
    'zhHant' => const LiveLocationStrings(
      '分享即時位置',
      '延長時間',
      '正在分享即時位置',
      '本機已停止，等待伺服器確認',
      '定位已暫停',
      '直到手動停止',
      '將持續傳送你的實際位置，切換帳號或進入背景後仍會分享。系統休眠時可能暫停。',
      '無法更新即時位置，請檢查定位權限和網路。',
      '# 分鐘',
      '1 小時',
      '# 小時',
      '剩餘 #',
    ),
    'ja' => const LiveLocationStrings(
      '現在地をリアルタイムで共有',
      '時間を延長',
      '現在地を共有中',
      '端末では停止済み。サーバーの確認待ち',
      '位置情報の更新は一時停止中',
      '停止するまで',
      'アカウントの切り替え後やバックグラウンドでも実際の現在地を送信します。スリープ中は中断する場合があります。',
      '位置情報の権限と接続を確認してください。',
      '# 分',
      '1 時間',
      '# 時間',
      '残り #',
    ),
    'ko' => const LiveLocationStrings(
      '실시간 위치 공유',
      '시간 연장',
      '실시간 위치 공유 중',
      '기기에서 중지됨. 서버 확인 대기 중',
      '위치 업데이트 일시 중지',
      '직접 중지할 때까지',
      '계정을 바꾸거나 백그라운드로 전환해도 실제 위치를 전송합니다. 절전 모드에서는 일시 중지될 수 있습니다.',
      '위치 권한과 네트워크 연결을 확인하세요.',
      '#분',
      '1시간',
      '#시간',
      '# 남음',
    ),
    'fr' => const LiveLocationStrings(
      'Partager la position en direct',
      'Prolonger',
      'Partage de position en direct',
      'Arrêt local effectué, confirmation du serveur en attente',
      'Localisation suspendue',
      'Jusqu’à l’arrêt',
      'Votre position réelle sera envoyée en arrière-plan et après un changement de compte. La mise en veille peut suspendre les mises à jour.',
      'Vérifiez l’accès à votre position et votre connexion.',
      '# min',
      '1 h',
      '# h',
      'Encore #',
    ),
    'de' => const LiveLocationStrings(
      'Live-Standort teilen',
      'Dauer verlängern',
      'Live-Standort wird geteilt',
      'Lokal beendet, Serverbestätigung steht aus',
      'Standort pausiert',
      'Bis zum Beenden',
      'Dein tatsächlicher Standort wird auch nach einem Kontowechsel und im Hintergrund gesendet. Im Ruhezustand sind Pausen möglich.',
      'Prüfe die Standortberechtigung und die Verbindung.',
      '# Min.',
      '1 Std.',
      '# Std.',
      'Noch #',
    ),
    'es' => const LiveLocationStrings(
      'Compartir ubicación en tiempo real',
      'Ampliar duración',
      'Compartiendo ubicación',
      'Detenido en el dispositivo. Falta confirmación del servidor',
      'Ubicación en pausa',
      'Hasta detenerla',
      'Se enviará tu ubicación real incluso al cambiar de cuenta o pasar a segundo plano. Puede pausarse en reposo.',
      'Comprueba los permisos de ubicación y la conexión.',
      '# min',
      '1 hora',
      '# horas',
      'Quedan #',
    ),
    _ => const LiveLocationStrings(
      'Share live location',
      'Extend sharing',
      'Sharing live location',
      'Stopped on this device, awaiting server confirmation',
      'Location updates paused',
      'Until stopped',
      'Your actual location will be sent in the background and after switching accounts. Updates may pause during sleep.',
      'Check location permissions and your network connection.',
      '# min',
      '1 hour',
      '# hours',
      '# left',
    ),
  };
}
