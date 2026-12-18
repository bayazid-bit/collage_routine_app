import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

/// One song that can be attached to a story. Only a reference is stored in the story
/// (title, artist, cover and the 30-second preview link). The audio itself is streamed
/// from Apple's public iTunes service when the story is viewed; we never store the music.
class MusicTrack {
  final String id, title, artist, art, url;
  /// true for full-length licensed songs; [start] is where playback begins (seconds); [dur] is the song length.
  final bool full;
  final int start, dur;
  const MusicTrack({required this.id, required this.title, required this.artist, required this.art, required this.url, this.full = false, this.start = 0, this.dur = 30});

  MusicTrack withStart(int s) => MusicTrack(id: id, title: title, artist: artist, art: art, url: url, full: full, start: s, dur: dur);

  Map<String, dynamic> toMap() => {'id': id, 'title': title, 'artist': artist, 'art': art, 'url': url, if (full) 'full': true, if (start > 0) 's': start, if (full) 'd': dur};

  static MusicTrack? fromMap(dynamic m) {
    if (m is! Map) return null;
    final url = '${m['url'] ?? ''}';
    if (url.isEmpty) return null;
    return MusicTrack(
        id: '${m['id'] ?? ''}',
        title: '${m['title'] ?? ''}',
        artist: '${m['artist'] ?? ''}',
        art: '${m['art'] ?? ''}',
        url: url,
        full: m['full'] == true,
        start: ((m['s'] as num?) ?? 0).toInt(),
        dur: ((m['d'] as num?) ?? 30).toInt());
  }
}

/// FULL-LENGTH songs that are legal to use: free-licensed (Creative Commons) music from Jamendo.
/// Register a free account at https://devportal.jamendo.com , create an app, and paste its "client id" here.
/// Leave it empty to hide the tab. Jamendo's licence allows free, non-commercial use with credit to the artist.
/// NOTE: songs by Bollywood / Bangladeshi / Pakistani labels are copyrighted. They cannot be used in full, even inside
/// your own app, without a licence from the label. That is why only the 30-second previews are offered for them.
const kJamendoClientId = '';

/// Trending and search through Apple's free public iTunes / Apple Music charts (no account or key needed).
/// Songs from Bangladesh, India and Pakistan: each tab tries that country's chart first and falls back
/// to popular artists of that region if the chart is not available.
class MusicService {
  static const regions = {'bd': 'বাংলাদেশ', 'in': 'ভারত', 'pk': 'পাকিস্তান'};

  static const _fallback = {
    'bd': ['Bangla new song', 'Tahsan', 'Habib Wahid', 'Arman Alif', 'Pritom Hasan', 'Coke Studio Bangla'],
    'in': ['Arijit Singh', 'Bollywood hits', 'Punjabi hits', 'Anuv Jain', 'Pritam'],
    'pk': ['Atif Aslam', 'Coke Studio Pakistan', 'Asim Azhar', 'Pasoori', 'Nusrat Fateh Ali Khan'],
  };

  static final Map<String, List<MusicTrack>> _cache = {};
  static final Map<String, int> _cacheAt = {};

  static Future<dynamic> _getJson(String url) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await c.getUrl(Uri.parse(url));
      final res = await req.close().timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return null;
      return jsonDecode(await res.transform(utf8.decoder).join());
    } catch (_) {
      return null;
    } finally {
      c.close(force: true);
    }
  }

  static List<MusicTrack> _parse(dynamic json) {
    final out = <MusicTrack>[];
    try {
      final list = (json is Map ? json['results'] : null) as List? ?? const [];
      for (final r in list) {
        if (r is! Map) continue;
        final url = '${r['previewUrl'] ?? ''}';
        if (url.isEmpty) continue;
        out.add(MusicTrack(
          id: '${r['trackId'] ?? url.hashCode}',
          title: '${r['trackName'] ?? ''}',
          artist: '${r['artistName'] ?? ''}',
          art: '${r['artworkUrl100'] ?? ''}',
          url: url,
        ));
      }
    } catch (_) {}
    return out;
  }

  /// Search the song catalogue. [cc] is the store country to try first; if it has no store we try India, then the US.
  static Future<List<MusicTrack>> search(String term, {String cc = 'in'}) async {
    final q = Uri.encodeQueryComponent(term);
    for (final country in {cc, 'in', 'us'}) {
      final json = await _getJson(
          'https://itunes.apple.com/search?term=$q&country=$country&media=music&entity=song&limit=30');
      final r = _parse(json);
      if (r.isNotEmpty) return r;
    }
    return [];
  }

  /// Free-licensed full songs (Jamendo). Needs [kJamendoClientId].
  static Future<List<MusicTrack>> jamendo(String term) async {
    if (kJamendoClientId.isEmpty) return [];
    final q = term.trim().isEmpty ? '&order=popularity_week' : '&search=${Uri.encodeQueryComponent(term.trim())}';
    final json = await _getJson('https://api.jamendo.com/v3.0/tracks/?client_id=$kJamendoClientId&format=json&limit=30&audioformat=mp32&imagesize=100$q');
    final out = <MusicTrack>[];
    try {
      for (final r in (json is Map ? json['results'] : null) as List? ?? const []) {
        if (r is! Map) continue;
        final url = '${r['audio'] ?? ''}';
        if (url.isEmpty) continue;
        out.add(MusicTrack(
          id: 'j${r['id']}',
          title: '${r['name'] ?? ''}',
          artist: '${r['artist_name'] ?? ''}',
          art: '${r['image'] ?? ''}',
          url: url,
          full: true,
          dur: int.tryParse('${r['duration'] ?? 30}') ?? 30,
        ));
      }
    } catch (_) {}
    return out;
  }

  /// Trending songs for 'bd', 'in' or 'pk' (30-second previews), or 'full' (free-licensed full songs). Cached for 30 minutes.
  static Future<List<MusicTrack>> trending(String cc) async {
    if (cc == 'full') return jamendo('');
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_cache[cc] != null && now - (_cacheAt[cc] ?? 0) < 30 * 60 * 1000) return _cache[cc]!;
    var out = <MusicTrack>[];
    try {
      final chart = await _getJson('https://rss.applemarketingtools.com/api/v2/$cc/music/most-played/30/songs.json');
      final results = (chart is Map ? (chart['feed'] is Map ? chart['feed']['results'] : null) : null) as List? ?? const [];
      final ids = results.map((e) => e is Map ? '${e['id'] ?? ''}' : '').where((e) => e.isNotEmpty).take(30).join(',');
      if (ids.isNotEmpty) {
        final look = await _getJson('https://itunes.apple.com/lookup?id=$ids&country=$cc');
        out = _parse(look);
      }
    } catch (_) {}
    if (out.length < 6) {
      // chart missing for this country: show popular songs of the region instead
      final terms = (_fallback[cc] ?? const ['Top songs']).take(4).toList();
      final lists = await Future.wait(terms.map((t) => search(t, cc: cc)));
      final seen = <String>{};
      out = [
        for (final l in lists)
          for (final t in l.take(8))
            if (seen.add(t.id)) t
      ];
    }
    if (out.isNotEmpty) {
      _cache[cc] = out;
      _cacheAt[cc] = now;
    }
    return out;
  }
}

/// One shared player so two songs never play at once (picker preview and story viewer).
class StoryAudio {
  static final AudioPlayer _p = AudioPlayer();

  static Future<void> play(String url, {bool loop = true, int start = 0, double volume = 1.0}) async {
    try {
      await _p.stop();
      await _p.setReleaseMode(loop ? ReleaseMode.loop : ReleaseMode.stop);
      await _p.play(UrlSource(url), volume: volume, position: start > 0 ? Duration(seconds: start) : null);
    } catch (_) {}
  }

  static Future<void> setVolume(double v) async {
    try {
      await _p.setVolume(v);
    } catch (_) {}
  }

  static Future<void> pause() async {
    try {
      await _p.pause();
    } catch (_) {}
  }

  static Future<void> resume() async {
    try {
      await _p.resume();
    } catch (_) {}
  }

  static Future<void> stop() async {
    try {
      await _p.stop();
    } catch (_) {}
  }
}

/// Opens the song picker. Returns the chosen song or null.
Future<MusicTrack?> pickMusic(BuildContext context) {
  return showModalBottomSheet<MusicTrack>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => SizedBox(height: MediaQuery.of(context).size.height * 0.86, child: const _MusicSheet()),
  ).whenComplete(StoryAudio.stop);
}

class _MusicSheet extends StatefulWidget {
  const _MusicSheet();
  @override
  State<_MusicSheet> createState() => _MusicSheetState();
}

class _MusicSheetState extends State<_MusicSheet> {
  final _q = TextEditingController();
  String _cc = 'bd';
  List<MusicTrack> _items = [];
  bool _loading = true;
  String? _playing;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _loadTrending();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  Future<void> _loadTrending() async {
    setState(() => _loading = true);
    final r = await MusicService.trending(_cc);
    if (mounted && _q.text.trim().isEmpty) {
      setState(() {
        _items = r;
        _loading = false;
      });
    }
  }

  void _onSearch(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), () async {
      final t = v.trim();
      if (t.isEmpty) return _loadTrending();
      setState(() => _loading = true);
      final r = _cc == 'full' ? await MusicService.jamendo(t) : await MusicService.search(t, cc: _cc == 'bd' ? 'in' : _cc);
      if (mounted) {
        setState(() {
          _items = r;
          _loading = false;
        });
      }
    });
  }

  Future<void> _toggle(MusicTrack t) async {
    if (_playing == t.id) {
      await StoryAudio.stop();
      if (mounted) setState(() => _playing = null);
    } else {
      setState(() => _playing = t.id);
      await StoryAudio.play(t.url);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: TextField(
          controller: _q,
          onChanged: _onSearch,
          decoration: InputDecoration(
            hintText: 'গান বা শিল্পীর নাম খুঁজুন',
            prefixIcon: const Icon(Icons.search),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
            isDense: true,
          ),
        ),
      ),
      SizedBox(
        height: 44,
        child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
          for (final e in {...MusicService.regions, if (kJamendoClientId.isNotEmpty) 'full': 'ফুল গান (ফ্রি)'}.entries)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: ChoiceChip(
                label: Text(e.key == 'full' ? '🎵 ${e.value}' : '🔥 ${e.value}'),
                selected: _cc == e.key,
                onSelected: (_) {
                  _q.clear();
                  setState(() => _cc = e.key);
                  _loadTrending();
                },
              ),
            ),
        ]),
      ),
      Expanded(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _items.isEmpty
                ? Center(child: Text('গান পাওয়া যায়নি। ইন্টারনেট দেখুন বা অন্য নামে খুঁজুন।', style: TextStyle(color: cs.outline)))
                : ListView.builder(
                    itemCount: _items.length,
                    itemBuilder: (_, i) {
                      final t = _items[i];
                      final on = _playing == t.id;
                      return ListTile(
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: t.art.isEmpty
                              ? Container(width: 48, height: 48, color: cs.primaryContainer, child: const Icon(Icons.music_note))
                              : Image.network(t.art, width: 48, height: 48, fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => Container(width: 48, height: 48, color: cs.primaryContainer, child: const Icon(Icons.music_note))),
                        ),
                        title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(t.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(icon: Icon(on ? Icons.pause_circle_filled : Icons.play_circle_fill, size: 32), onPressed: () => _toggle(t)),
                          FilledButton(onPressed: () => Navigator.pop(context, t), child: const Text('নিন')),
                        ]),
                        onTap: () => _toggle(t),
                      );
                    },
                  ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Text(_cc == 'full' ? 'ফ্রি-লাইসেন্স করা পুরো গান (Jamendo, শিল্পীর ক্রেডিটসহ)।' : '৩০ সেকেন্ডের প্রিভিউ, Apple Music/iTunes থেকে। গান আমরা সংরক্ষণ করি না।',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: cs.outline)),
      ),
    ]);
  }
}
