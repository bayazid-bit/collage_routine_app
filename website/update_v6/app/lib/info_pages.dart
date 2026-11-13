import 'package:flutter/material.dart';

class _Page extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const _Page(this.title, this.children);
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: ListView(padding: const EdgeInsets.all(20), children: children),
      );
}

Widget _h(String t) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 6),
      child: Text(t, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
    );

class AboutAppPage extends StatelessWidget {
  const AboutAppPage({super.key});
  @override
  Widget build(BuildContext context) => _Page('About the App', [
        const Icon(Icons.calendar_month_rounded, size: 64),
        _h('RGC Routine'),
        const Text(
            'RGC Routine shows your daily class schedule with start-end time, '
            'subject and teacher name. It opens on today\'s routine and lets you view '
            'any other day. The routine is saved on your phone, so it works offline '
            'and updates automatically when you are online.\n\n'
            'You also receive notices from the college, such as sudden vacations. '
            'Dismiss a notice and it will not appear again.'),
        _h('Version'),
        const Text('1.0.0'),
      ]);
}

class AboutAuthorPage extends StatelessWidget {
  const AboutAuthorPage({super.key});
  @override
  Widget build(BuildContext context) => _Page('About the Author', [
        const CircleAvatar(radius: 40, child: Icon(Icons.person, size: 44)),
        _h('Bayazid'),
        const Text('CEO, AlienTech BD'),
        const SizedBox(height: 12),
        const Text(
            'This app was designed and developed by Bayazid of AlienTech BD '
            'to make college routines and notices easy to access for students.'),
      ]);
}

class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key});
  @override
  Widget build(BuildContext context) => _Page('Privacy Policy', [
        const Text('Last updated: November 2026'),
        _h('Who we are'),
        const Text('RGC Routine is developed by Bayazid, AlienTech BD.'),
        _h('Information we collect'),
        const Text(
            '• Google account info: your name, email address and profile photo, '
            'received when you sign in with Google.\n'
            '• Notice activity: when you open or dismiss a notice, we record the '
            'notice, your account ID and the time.\n'
            '• App usage: each time you open the app we record the time and your '
            'approximate location, so we can count how often the app is used.\n'
            '• Approximate location: location access is required to use the app. '
            'We record your approximate (coarse) location when you open the app and '
            'when you open or dismiss a notice.\n'
            '• Notification token: used to deliver push notifications to your phone.\n'
            '• Your own classes: classes you add yourself are stored privately under '
            'your account and can be seen only by you.\n'
            '• Sharing and class: when you share the app we record the friend name you '
            'enter, the app you used to share and the time. We also save your selected '
            'class so it is restored when you sign in again.'),
        _h('How we use it'),
        const Text(
            '• To sign you in and keep your account secure.\n'
            '• To let the college admin know that notices were seen.\n'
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
            'You can turn off location permission in your phone settings, but the app '
            'will not work until it is turned on again. You can sign out from the '
            'menu. To request deletion of your data, contact the author.'),
        _h('Contact'),
        const Text('Bayazid, CEO, AlienTech BD\nEmail: your-email@example.com'),
      ]);
}
