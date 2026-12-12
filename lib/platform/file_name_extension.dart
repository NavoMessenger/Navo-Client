String? ensureFileNameExtension(String? name, String? mime) {
  if (name == null || name.isEmpty) return name;
  final base = name.replaceAll('\\', '/').split('/').last;
  final dot = base.lastIndexOf('.');
  if (dot > 0 && dot < base.length - 1) return name;
  final ext = _extensionForMime(mime);
  if (ext == null) return name;
  return '$name.$ext';
}

String? _extensionForMime(String? mime) {
  if (mime == null || mime.isEmpty) return null;
  switch (mime.toLowerCase()) {
    case 'application/pdf':
      return 'pdf';
    case 'text/plain':
      return 'txt';
    case 'text/csv':
      return 'csv';
    case 'text/html':
      return 'html';
    case 'application/json':
      return 'json';
    case 'application/xml':
    case 'text/xml':
      return 'xml';
    case 'application/zip':
      return 'zip';
    case 'application/vnd.rar':
    case 'application/x-rar-compressed':
      return 'rar';
    case 'application/x-7z-compressed':
      return '7z';
    case 'application/x-tar':
      return 'tar';
    case 'application/gzip':
      return 'gz';
    case 'application/msword':
      return 'doc';
    case 'application/vnd.openxmlformats-officedocument.wordprocessingml.document':
      return 'docx';
    case 'application/vnd.ms-excel':
      return 'xls';
    case 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet':
      return 'xlsx';
    case 'application/vnd.ms-powerpoint':
      return 'ppt';
    case 'application/vnd.openxmlformats-officedocument.presentationml.presentation':
      return 'pptx';
    case 'application/rtf':
      return 'rtf';
    case 'application/epub+zip':
      return 'epub';
    case 'application/vnd.android.package-archive':
      return 'apk';
    case 'image/jpeg':
      return 'jpg';
    case 'image/png':
      return 'png';
    case 'image/gif':
      return 'gif';
    case 'image/webp':
      return 'webp';
    case 'image/bmp':
      return 'bmp';
    case 'image/svg+xml':
      return 'svg';
    case 'image/heic':
      return 'heic';
    case 'audio/mpeg':
      return 'mp3';
    case 'audio/mp4':
      return 'm4a';
    case 'audio/aac':
      return 'aac';
    case 'audio/wav':
      return 'wav';
    case 'audio/ogg':
      return 'ogg';
    case 'audio/flac':
      return 'flac';
    case 'video/mp4':
      return 'mp4';
    case 'video/quicktime':
      return 'mov';
    case 'video/x-matroska':
      return 'mkv';
    case 'video/webm':
      return 'webm';
    case 'video/x-msvideo':
      return 'avi';
    case 'video/3gpp':
      return '3gp';
    default:
      return null;
  }
}
