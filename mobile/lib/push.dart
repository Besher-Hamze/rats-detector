import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

/// Firebase Cloud Messaging: the laptop sends alerts to this topic.
const alertTopic = 'rat-alerts';

class PushState {
  PushState(this.ready, this.message);
  final bool ready;
  final String message;
}

Future<PushState> setupPush() async {
  try {
    await Firebase.initializeApp();
    final messaging = FirebaseMessaging.instance;
    final settings = await messaging.requestPermission();
    if (settings.authorizationStatus == AuthorizationStatus.denied) {
      return PushState(false, 'الإشعارات مرفوضة من إعدادات الهاتف');
    }
    await messaging.subscribeToTopic(alertTopic);
    return PushState(true, 'الإشعارات مفعّلة');
  } catch (_) {
    return PushState(false, 'تعذّر تفعيل الإشعارات. تأكد من خدمات Google والإنترنت.');
  }
}
