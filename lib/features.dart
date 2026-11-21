import 'package:cloud_firestore/cloud_firestore.dart';

/// Switches the admin can flip in the admin panel (Chat & features page) to stay inside
/// the free Firebase limits. Loaded once when the app starts (1 read).
class Features {
  static bool chat = true, likes = true, push = false;

  static Future<void> load() async {
    try {
      final s = await FirebaseFirestore.instance
          .collection('app_config')
          .doc('features')
          .get()
          .timeout(const Duration(seconds: 6));
      final d = s.data();
      if (d != null) {
        chat = d['chat'] != false;
        likes = d['likes'] != false;
        push = d['push'] == true;
      }
    } catch (_) {}
  }
}
