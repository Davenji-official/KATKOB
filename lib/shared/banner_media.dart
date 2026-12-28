import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FileOptions;
import 'package:video_player/video_player.dart';
import '../core/api.dart';

Future<Map> loadBannerMedia() async => (await rpc('banner_media') as Map?) ?? {};
bool isVideo(String url) => RegExp(r'\.(mp4|webm|mov)$', caseSensitive: false).hasMatch(url);

/// Photo ou vidéo d'une bannière (la vidéo tourne en boucle, sans son).
class BannerMedia extends StatefulWidget {
  final String id;
  const BannerMedia(this.id, {super.key});
  @override
  State<BannerMedia> createState() => _BannerMediaState();
}

class _BannerMediaState extends State<BannerMedia> {
  String url = '';
  VideoPlayerController? video;

  @override
  void initState() {
    super.initState();
    start();
  }

  Future<void> start() async {
    try {
      url = '${(await loadBannerMedia())[widget.id] ?? ''}';
      if (url.isNotEmpty && isVideo(url)) {
        final v = video = VideoPlayerController.networkUrl(Uri.parse(url));
        await v.initialize();
        await v.setVolume(0);
        await v.setLooping(true);
        await v.play();
      }
      if (mounted) setState(() {});
    } catch (_) {/* la bannière reste affichée en texte */}
  }

  @override
  void dispose() {
    video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = video;
    if (url.isEmpty || (v != null && !v.value.isInitialized)) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ClipRRect(borderRadius: BorderRadius.circular(14), child: AspectRatio(
        aspectRatio: v?.value.aspectRatio ?? 16 / 9,
        child: v != null ? VideoPlayer(v) : Image.network(url, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox.shrink()),
      )),
    );
  }
}

/// Administration: envoyer une photo ou une vidéo depuis l'appareil.
class BannerMediaManager extends StatefulWidget {
  final List rows;
  const BannerMediaManager(this.rows, {super.key});
  @override
  State<BannerMediaManager> createState() => _BannerMediaManagerState();
}

class _BannerMediaManagerState extends State<BannerMediaManager> {
  Map media = {};
  String message = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      media = await loadBannerMedia();
    } catch (e) {
      message = '$e';
    }
    if (mounted) setState(() {});
  }

  Future<void> send(String id, bool video) async {
    final picker = ImagePicker();
    final x = video ? await picker.pickVideo(source: ImageSource.gallery) : await picker.pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
    if (x == null) return;
    try {
      setState(() => message = 'Envoi en cours…');
      final bytes = await x.readAsBytes();
      if (bytes.length > 20 * 1024 * 1024) throw 'Fichier trop lourd (20 Mo maximum)';
      var ext = x.name.split('.').last.toLowerCase();
      if (video && !['mp4', 'webm', 'mov'].contains(ext)) throw 'Vidéo MP4, WEBM ou MOV seulement';
      if (!video && !['jpg', 'jpeg', 'png', 'webp', 'gif'].contains(ext)) ext = 'jpg';
      final path = '$id-${DateTime.now().millisecondsSinceEpoch}.$ext';
      final type = video ? (ext == 'mov' ? 'video/quicktime' : 'video/$ext') : 'image/${ext == 'jpg' ? 'jpeg' : ext}';
      await sb.storage.from('banner-media').uploadBinary(path, bytes, fileOptions: FileOptions(contentType: type));
      await rpc('admin_set_banner_media', {'p_id': id, 'p_url': sb.storage.from('banner-media').getPublicUrl(path)});
      message = 'Enregistré';
    } catch (e) {
      message = 'Échec: $e';
    }
    await load();
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Photos et vidéos des bannières', style: TextStyle(fontWeight: FontWeight.w800)),
        if (rows.isEmpty) const Text('Créez d’abord une bannière ci-dessous.'),
        for (final b in rows) Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, children: [
          Text('${b['title']}${media['${b['id']}'] != null ? ' ✓' : ''}'),
          FilledButton.icon(onPressed: () => send('${b['id']}', false), icon: const Icon(Icons.photo), label: const Text('Photo')),
          FilledButton.icon(onPressed: () => send('${b['id']}', true), icon: const Icon(Icons.videocam), label: const Text('Vidéo')),
          TextButton(onPressed: () async { await rpc('admin_set_banner_media', {'p_id': b['id'], 'p_url': null}); load(); }, child: const Text('Retirer')),
        ]),
        if (message.isNotEmpty) Text(message),
      ]);
  }
}
