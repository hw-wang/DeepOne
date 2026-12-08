import '../share_code/guest_fs.dart';

/// Removes the pre-remote `deepone-core` Skill cache from the on-device engine.
///
/// The product instructions now come from the gateway at the session's first
/// step; nothing writes them to the engine's DSH home any more. A device that
/// ran an older build may still carry the folder, its flat-file form, or the
/// fetch metadata, and the local skill catalog would discover the folder.
/// Best-effort: a missing runtime or a failed delete leaves the app running.
Future<void> purgeCloudSkillCache() async {
  final fs = await GuestFs.local();
  if (fs == null) return;
  try {
    final folder = fs.dir('${GuestFs.skillsRoot}/deepone-core');
    if (folder.existsSync()) folder.deleteSync(recursive: true);
    final flat = fs.file('${GuestFs.skillsRoot}/deepone-core.md');
    if (flat.existsSync()) flat.deleteSync();
    final meta = fs.file('${GuestFs.dshHome}/dsh-app/deepone-core.json');
    if (meta.existsSync()) meta.deleteSync();
  } catch (_) {
    // The next launch retries; a leftover copy must not stop startup.
  }
}
