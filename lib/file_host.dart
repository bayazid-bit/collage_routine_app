import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Anonymous permanent file hosting (Catbox). Stories, chat pictures, videos, voice notes and big files are
/// uploaded here and only a small link is saved in Firestore, so there are no size limits from Firestore.
///
/// IMPORTANT, please read:
///  * Anyone who has a file link can open the file. Links are random, but they are not secret. Do not put private
///    documents here. (Students may be under 18: think before keeping personal photos.)
///  * Catbox is a free service run by one person. "Forever" is the goal of the service, not a guarantee. If it
///    stops, every file stored there is lost. Keep important originals elsewhere too.
///  * Anonymous uploads cannot be deleted. To be able to delete files when a message or story is deleted, create a free
///    Catbox account (https://catbox.moe/user/manage.php), copy its "userhash" and paste it below.
///  * Catbox forbids illegal content and has a 200 MB limit per file (we allow 100 MB).
const kCatboxUserhash = '';
const kHostPrefix = 'https://files.catbox.moe/';
const kMaxHostedBytes = 100 * 1024 * 1024;

/// Only links on our host are ever opened. This stops somebody from putting a link to another website in a story or
/// message to see other students' IP addresses.
bool isHostedUrl(String? u) => u != null && u.startsWith(kHostPrefix) && !u.contains(' ') && !u.contains('\n');

class FileHost {
  static String _safeName(String n) {
    final s = n.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    if (s.isEmpty) return 'file';
    return s.length > 60 ? s.substring(s.length - 60) : s;
  }

  static Future<String?> _post(Stream<List<int>> data, int length, String filename, void Function(double)? onProgress) async {
    final boundary = '----rgc${DateTime.now().microsecondsSinceEpoch}';
    final hash = kCatboxUserhash.isEmpty ? '' : '--$boundary\r\nContent-Disposition: form-data; name="userhash"\r\n\r\n$kCatboxUserhash\r\n';
    final head = utf8.encode('--$boundary\r\nContent-Disposition: form-data; name="reqtype"\r\n\r\nfileupload\r\n$hash'
        '--$boundary\r\nContent-Disposition: form-data; name="fileToUpload"; filename="${_safeName(filename)}"\r\n'
        'Content-Type: application/octet-stream\r\n\r\n');
    final tail = utf8.encode('\r\n--$boundary--\r\n');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.postUrl(Uri.parse('https://catbox.moe/user/api.php'));
      req.headers.set('Content-Type', 'multipart/form-data; boundary=$boundary');
      req.contentLength = head.length + length + tail.length;
      req.add(head);
      var sent = 0;
      await req.addStream(data.map((c) {
        sent += c.length;
        if (length > 0) onProgress?.call(sent / length);
        return c;
      }));
      req.add(tail);
      final res = await req.close().timeout(const Duration(minutes: 10));
      final body = (await res.transform(utf8.decoder).join()).trim();
      if (res.statusCode == 200 && isHostedUrl(body)) return body;
    } catch (_) {
    } finally {
      client.close(force: true);
    }
    return null;
  }

  /// Uploads a file from disk (streamed, so a 100 MB video does not fill the phone's memory). Returns the link or null.
  static Future<String?> uploadFile(File f, {String? name, void Function(double)? onProgress}) async {
    try {
      final len = await f.length();
      if (len == 0 || len > kMaxHostedBytes) return null;
      for (var i = 0; i < 2; i++) {
        final u = await _post(f.openRead(), len, name ?? f.uri.pathSegments.last, onProgress);
        if (u != null) return u;
      }
    } catch (_) {}
    return null;
  }

  static Future<String?> uploadBytes(Uint8List b, String name, {void Function(double)? onProgress}) async {
    if (b.isEmpty || b.length > kMaxHostedBytes) return null;
    for (var i = 0; i < 2; i++) {
      final u = await _post(Stream<List<int>>.value(b), b.length, name, onProgress);
      if (u != null) return u;
    }
    return null;
  }

  /// Downloads a hosted file to the phone's cache (kept for next time). Returns null when it fails.
  static Future<File?> download(String url, {void Function(double)? onProgress}) async {
    if (!isHostedUrl(url)) return null;
    final f = File('${Directory.systemTemp.path}/dl_${_safeName(Uri.parse(url).pathSegments.last)}');
    try {
      if (await f.exists() && await f.length() > 0) return f;
    } catch (_) {}
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await c.getUrl(Uri.parse(url));
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) return null;
      final total = res.contentLength;
      var got = 0;
      final sink = f.openWrite();
      await for (final ch in res) {
        sink.add(ch);
        got += ch.length;
        if (total > 0) onProgress?.call(got / total);
      }
      await sink.close();
      return f;
    } catch (_) {
      try {
        if (await f.exists()) await f.delete();
      } catch (_) {}
      return null;
    } finally {
      c.close(force: true);
    }
  }

  /// Deletes a file you uploaded. Works only when [kCatboxUserhash] is set; otherwise does nothing.
  static Future<void> delete(String url) async {
    if (kCatboxUserhash.isEmpty || !isHostedUrl(url)) return;
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await c.postUrl(Uri.parse('https://catbox.moe/user/api.php'));
      req.headers.set('Content-Type', 'application/x-www-form-urlencoded');
      final name = Uri.parse(url).pathSegments.last;
      req.write('reqtype=deletefiles&userhash=${Uri.encodeQueryComponent(kCatboxUserhash)}&files=${Uri.encodeQueryComponent(name)}');
      final res = await req.close().timeout(const Duration(seconds: 15));
      await res.drain<void>();
    } catch (_) {
    } finally {
      c.close(force: true);
    }
  }
}
