import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'analytics.dart';

class _Page extends StatefulWidget {
  final String title;
  final List<Widget> children;
  const _Page(this.title, this.children);
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  String get title => widget.title;
  List<Widget> get children => widget.children;

  @override
  void initState() {
    super.initState();
    const events = {
      'About the App': 'view_about_app',
      'About the Author': 'view_about_author',
      'Privacy Policy': 'view_privacy',
    };
    Analytics.track(events[widget.title] ?? 'view_page');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: ListView(padding: const EdgeInsets.all(20), children: children),
      );
}

Widget _h(String t) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 6),
      child: Text(t,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
    );

/// One tappable contact row: tap opens the link, the copy icon copies the handle.
class _ContactTile extends StatelessWidget {
  final IconData icon;
  final String title, subtitle, url, copy;
  const _ContactTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.url,
    required this.copy,
  });

  Future<void> _open(BuildContext context) async {
    Analytics.track('tap_contact', {'which': title});
    var ok = false;
    try {
      ok =
          await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok && context.mounted) {
      await Clipboard.setData(ClipboardData(text: copy));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text('Could not open the link. "$copy" was copied instead.')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: cs.primaryContainer,
          foregroundColor: cs.primary,
          child: Icon(icon),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(subtitle),
        trailing: IconButton(
          tooltip: 'Copy',
          icon: const Icon(Icons.copy, size: 20),
          onPressed: () async {
            Analytics.track('copy_contact', {'which': title});
            await Clipboard.setData(ClipboardData(text: copy));
            if (context.mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text('Copied: $copy')));
            }
          },
        ),
        onTap: () => _open(context),
      ),
    );
  }
}

class AboutAppPage extends StatelessWidget {
  const AboutAppPage({super.key});
  @override
  Widget build(BuildContext context) => _Page('About the App', [
        const Icon(Icons.calendar_month_rounded, size: 64),
        _h('RGC Routine'),
        const Text("If you want any help or any query, msg me. \n",
            style: TextStyle(fontStyle: FontStyle.italic)),
        const Text('This app was designed and developed'
            ' to make college routines and notices easy to access for students.\n\n'
            'RGC Routine shows your daily class schedule with start-end time, '
            'subject and teacher name. It opens on today\'s routine and lets you view '
            'any other day. The routine is saved on your phone, so it works offline '
            'and updates automatically when you are online.\n\n'
            'You also receive notices from the college, such as sudden vacations. '
            'Dismiss a notice and it will not appear again.\n\n\nDeveloped by MD.Bayazid, CEO of AlienTech BD ( ajayra softwares Ltd.)'),
        _h('Unofficial app'),
        const Text('This is an independent, unofficial app made by a student for students. '
            'It is not made, run, endorsed or approved by Ramganj Government College or any college authority. '
            'Notices shown here are shared in good faith; always check important news with the college.\n\n'
            'এটি শিক্ষার্থীদের তৈরি অনানুষ্ঠানিক অ্যাপ। রামগঞ্জ সরকারি কলেজ কর্তৃপক্ষের সাথে এর কোনো সম্পর্ক বা অনুমোদন নেই। '
            'গুরুত্বপূর্ণ খবর কলেজ থেকে যাচাই করে নেবেন।'),
        _h('Version'),
        const Text('1.0.0'),
        const Text("when the whole space is dark why the stars alone spark",
            style: TextStyle(fontStyle: FontStyle.italic)),
      ]);
}

class AboutAuthorPage extends StatelessWidget {
  const AboutAuthorPage({super.key});
  @override
  Widget build(BuildContext context) => _Page('About the Author', [
        CircleAvatar(
          radius: 50,
          child: ClipOval(
            child: Image.asset("assets/bayazid.jpg",
                width: 100, height: 100, fit: BoxFit.contain),
          ),
        ),
        _h('Bayazid'),
        const Text('CEO, AlienTech BD'),
        const SizedBox(height: 12),
        const Text(
            "If you want any help or any query, just msg me on whatsapp or instagram.\n" +
                "I will reply as soon as possible. \n",
            style: TextStyle(fontStyle: FontStyle.italic)),
        const SizedBox(height: 12),
        const Text(
            "I am a passionate programmer and electrical engineer from Bd"),
        const SizedBox(
          height: 15,
        ),
        const Text("when the whole space is dark why the stars alone spark",
            style: TextStyle(fontStyle: FontStyle.italic)),
        _h('Contact me'),
        const _ContactTile(
          icon: Icons.email_outlined,
          title: 'Email',
          subtitle: 'bayazid.mtu@gmail.com',
          url: 'mailto:bayazid.mtu@gmail.com?subject=RGC%20Routine%20app',
          copy: 'bayazid.mtu@gmail.com',
        ),
        const _ContactTile(
          icon: Icons.chat_outlined,
          title: 'WhatsApp',
          subtitle: 'biosInterrupt',
          url: 'https://wa.me/biosInterrupt',
          copy: 'biosInterrupt',
        ),
        const _ContactTile(
          icon: Icons.camera_alt_outlined,
          title: 'Instagram',
          subtitle: '@bayazid.mtu.369',
          url: 'https://instagram.com/bayazid.mtu.369',
          copy: 'bayazid.mtu.369',
        ),
        const _ContactTile(
          icon: Icons.code,
          title: 'GitHub',
          subtitle: 'github.com/bayazid-bit',
          url: 'https://github.com/bayazid-bit',
          copy: 'github.com/bayazid-bit',
        ),
      ]);
}

class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key});
  @override
  Widget build(BuildContext context) => _Page('Privacy Policy', [
        const Text('Last updated: November 2026'),
        _h('Who we are'),
        const Text('RGC Routine is developed by MD.Bayazid, AlienTech BD.'),
        _h('Information we collect'),
        const Text(
            '• Google account info: your name, email address and profile photo, '
            'received when you sign in with Google.\n'
            '• Notice activity: when you open or dismiss a notice, we record the '
            'notice, your account ID and the time.\n'
            '• App usage: each time you open the app we record the time and your '
            'approximate location, so we can count how often the app is used.\n'
            '• Approximate location (optional): if you allow it, the app reads the approximate location '
            'your phone has already saved (made by other apps). It never uses GPS and never asks the phone '
            'for a new location. It is recorded when you open the app, open a note, or read a notice.\n'
            '• Notification token: used to deliver push notifications to your phone.\n'
            '• Your own classes: classes you add yourself are stored privately under '
            'your account and can be seen only by you.\n'
            '• Sharing and class: when you share the app we record the friend name you '
            'enter, the app you used to share and the time. We also save your selected '
            'class so it is restored when you sign in again.\n'
            '• Class notes you post: the pictures, title, date and your name. They are '
            'visible to the students of that class and to the admin.\n'
            '• Activity in the app: which buttons and screens you use (for example '
            'changing class or day, opening About or Privacy) with the time, so the admin '
            'can see how the app is used and improve it.\n'
            '• App version: which version of the app is installed on your phone and when it '
            'changes, so the admin can see who still uses an older version.\n'
            '• Profile, chat and likes: the name and picture you choose, the messages you send '
            'to other students or groups, your @mentions, and the notes you like or view. '
            'Students in a chat can read its messages, and the admin can read chats to keep '
            'the app safe.\n'
            '• Stories: the pictures, videos, text and songs you add to a story, visible to other students for 24 hours. '
            'Songs are only 30-second previews streamed from Apple\'s public music service; we do not store the music.'),
        _h('How we use it'),
        const Text('• To sign you in and keep your account secure.\n'
            '• To let the app admin know that notices were seen.\n'
            '• To improve the app in the future, for example understanding where '
            'it is used.\n'
            '• To send you college notices.'),
        _h('Where it is stored'),
        const Text(
            'Data is stored with Google Firebase services. Only the admin can read '
            'notice activity. We do not sell your data and do not share it with '
            'advertisers.'),
        _h('Your choices'),
        const Text(
            'Location and notifications are optional: you can turn them off in your phone settings '
            'and the app keeps working (you will miss push alerts). You can sign out from the '
            'menu. To request deletion of your data, contact the author.'),
        _h('Contact'),
        const Text('Bayazid, CEO, AlienTech BD\nEmail: bayazid.mtu@gmail.com'),
        const Text("when the whole space is dark why the stars alone spark",
            style: TextStyle(fontStyle: FontStyle.italic)),
      ]);
}
