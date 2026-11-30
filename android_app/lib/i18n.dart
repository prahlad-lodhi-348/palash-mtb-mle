import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 'en' or 'hi'. Starts as the phone's language, then remembers the choice.
final ValueNotifier<String> appLang = ValueNotifier<String>(
    ui.PlatformDispatcher.instance.locale.languageCode == 'hi' ? 'hi' : 'en');

String tr(String key, [Map<String, String> args = const {}]) {
  final table = appLang.value == 'hi' ? _hi : _en;
  var text = table[key] ?? _en[key] ?? key;
  args.forEach((k, v) => text = text.replaceAll('{$k}', v));
  return text;
}

Future<File> _langFile() async =>
    File('${(await getApplicationSupportDirectory()).path}/lang.txt');

Future<void> loadSavedLanguage() async {
  try {
    final f = await _langFile();
    if (await f.exists()) {
      final v = (await f.readAsString()).trim();
      if (v == 'en' || v == 'hi') appLang.value = v;
    }
  } catch (_) {}
}

Future<void> setLanguage(String code) async {
  appLang.value = code;
  try {
    await (await _langFile()).writeAsString(code);
  } catch (_) {}
}

const Map<String, String> _en = {
  'hint': 'Or type Hindi text here…',
  'start': 'Start',
  'stop': 'Stop',
  'pause': 'Pause',
  'resume': 'Resume',
  'starting': 'Starting…',
  'preparing': 'Preparing…',
  'empty_idle': 'Tap Start and speak in Hindi,\nor type below.',
  'empty_listening':
      'Listening… every sentence is translated and spoken automatically.',
  'empty_wait':
      'Please wait while the translation model is being prepared.\nVoice and typing will be available shortly.',
  'paused_strip': '⏸ Paused: microphone is off',
  'speaking_strip': '🔊 Speaking the translation…',
  'speaking_strip_mic': '🔊 Speaking the translation (microphone is on)',
  'edit_title': 'Correct the Hindi text',
  'cancel': 'Cancel',
  'translate': 'Translate',
  'read_aloud': 'Read aloud in Hindi script:',
  'badge_ai': 'AI translation, not verified',
  'badge_dict': '✓ Dictionary',
  'replay': 'Play again',
  'tip_autospeak_on': 'Auto-speak is on',
  'tip_autospeak_off': 'Auto-speak is off',
  'tip_settings': 'Settings',
  'mic_failed': 'Could not start the microphone: {e}',
  'set_earphone': 'Earphone mode',
  'set_earphone_sub':
      'Turn on when the audio plays through earphones or a Bluetooth speaker. The microphone stays on while it speaks.',
  'set_autospeak': 'Speak translations automatically',
  'set_speed': 'Speaking speed',
  'speed_slow': 'Slow',
  'speed_normal': 'Normal',
  'speed_fast': 'Fast',
  'set_language': 'Language',
  'menu_clear': 'Clear all',
  'banner_download':
      'Downloading the offline translation model: {done} / {total} MB ({pct}%). Please stay on Wi-Fi. This happens only once.',
  'banner_loading': 'Preparing the translation engine…',
  'banner_error':
      'Model setup failed. Check your internet connection and tap Retry.',
  'retry': 'Retry',
  'fb_correct': 'Correct',
  'fb_wrong': 'Wrong',
  'fb_fix': 'Write correct Santhali',
  'fb_title': 'Correct the Santhali translation',
  'fb_correct_label': 'Correct Santhali (Ol Chiki)',
  'fb_note_label': 'Note (optional)',
  'fb_keyboard_tip':
      'Tip: add the "Santali (Ol Chiki)" keyboard in Gboard to type Ol Chiki. If it is not listed, write it in Devanagari in the note.',
  'fb_save': 'Save',
  'fb_saved': 'Feedback saved',
  'fb_none': 'No feedback to export yet',
  'fb_exported':
      '{n} feedback entries copied. Paste them into WhatsApp or Notes to share.',
  'menu_export': 'Export feedback',
  'badge_reviewed': '✓ Reviewed',
  'menu_reviewer_on': 'Reviewer mode (for Santhali speakers)',
  'menu_reviewer_off': 'Turn off reviewer mode',
  'rv_title': 'Reviewer mode',
  'rv_pin': 'Reviewer PIN',
  'rv_name': 'Your name',
  'rv_on': 'Reviewer mode is on',
  'rv_off': 'Reviewer mode is off',
  'rv_bad': 'Wrong PIN, or name is missing',
  'menu_help': 'Help & support',
  'help_title': 'Help & support',
  'help_intro':
      'Describe a problem or share a suggestion. You can attach a screenshot from your gallery.',
  'help_email_label': 'Support email',
  'help_issue': 'Problem / issue',
  'help_issue_hint': 'What happened?',
  'help_suggestion': 'Suggestion',
  'help_suggestion_hint': 'What would you like to improve?',
  'help_attach_screenshot': 'Attach screenshot',
  'help_remove_screenshot': 'Remove screenshot',
  'help_description_required': 'Describe a problem or add a suggestion.',
  'help_not_provided': 'Not provided',
  'help_subject': 'PALASH app support',
  'help_send': 'Email support',
  'help_email_failed':
      'Could not open an email app. Check that one is set up on this device.',
  'help_screenshot_failed': 'Could not select a screenshot.',
};

const Map<String, String> _hi = {
  'hint': 'या यहाँ हिंदी में टाइप करें…',
  'start': 'शुरू करें',
  'stop': 'बंद करें',
  'pause': 'विराम',
  'resume': 'जारी रखें',
  'starting': 'शुरू हो रहा है…',
  'preparing': 'तैयार हो रहा है…',
  'empty_idle': '"शुरू करें" दबाएँ और हिंदी में बोलें,\nया नीचे टाइप करें।',
  'empty_listening': 'सुन रहा है… हर वाक्य अपने आप अनुवादित होकर बोला जाएगा।',
  'empty_wait':
      'कृपया प्रतीक्षा करें, अनुवाद मॉडल तैयार हो रहा है।\nबोलना और टाइप करना जल्द ही उपलब्ध होगा।',
  'paused_strip': '⏸ विराम: माइक बंद है',
  'speaking_strip': '🔊 अनुवाद बोल रहा है…',
  'speaking_strip_mic': '🔊 अनुवाद बोल रहा है (माइक चालू है)',
  'edit_title': 'हिंदी पाठ सुधारें',
  'cancel': 'रद्द करें',
  'translate': 'अनुवाद करें',
  'read_aloud': 'हिंदी लिपि में पढ़कर बोलें:',
  'badge_ai': 'AI अनुवाद, सत्यापित नहीं',
  'badge_dict': '✓ शब्दकोश',
  'replay': 'फिर से सुनें',
  'tip_autospeak_on': 'अपने आप बोलना चालू है',
  'tip_autospeak_off': 'अपने आप बोलना बंद है',
  'tip_settings': 'सेटिंग्स',
  'mic_failed': 'माइक चालू नहीं हो सका: {e}',
  'set_earphone': 'ईयरफ़ोन मोड',
  'set_earphone_sub':
      'आवाज़ ईयरफ़ोन या ब्लूटूथ स्पीकर से आए तो चालू करें। बोलते समय भी माइक चालू रहता है।',
  'set_autospeak': 'अनुवाद अपने आप बोलें',
  'set_speed': 'बोलने की गति',
  'speed_slow': 'धीमी',
  'speed_normal': 'सामान्य',
  'speed_fast': 'तेज़',
  'set_language': 'भाषा',
  'menu_clear': 'सब साफ़ करें',
  'banner_download':
      'ऑफ़लाइन अनुवाद मॉडल डाउनलोड हो रहा है: {done} / {total} MB ({pct}%)। कृपया Wi-Fi पर रहें। यह केवल एक बार होगा।',
  'banner_loading': 'अनुवाद इंजन तैयार हो रहा है…',
  'banner_error':
      'मॉडल सेटअप नहीं हो सका। इंटरनेट जाँचें और पुनः प्रयास दबाएँ।',
  'retry': 'पुनः प्रयास',
  'fb_correct': 'सही',
  'fb_wrong': 'गलत',
  'fb_fix': 'सही संताली लिखें',
  'fb_title': 'संताली अनुवाद सुधारें',
  'fb_correct_label': 'सही संताली (ओल चिकी)',
  'fb_note_label': 'टिप्पणी (वैकल्पिक)',
  'fb_keyboard_tip':
      'सुझाव: ओल चिकी लिखने के लिए Gboard में "Santali (Ol Chiki)" कीबोर्ड जोड़ें। सूची में न हो तो टिप्पणी में देवनागरी में लिखें।',
  'fb_save': 'सहेजें',
  'fb_saved': 'प्रतिक्रिया सहेजी गई',
  'fb_none': 'निर्यात के लिए अभी कोई प्रतिक्रिया नहीं है',
  'fb_exported':
      '{n} प्रतिक्रियाएँ कॉपी हुईं। साझा करने के लिए WhatsApp या Notes में पेस्ट करें।',
  'menu_export': 'प्रतिक्रिया निर्यात करें',
  'badge_reviewed': '✓ जाँचा गया',
  'menu_reviewer_on': 'समीक्षक मोड (संताली भाषियों के लिए)',
  'menu_reviewer_off': 'समीक्षक मोड बंद करें',
  'rv_title': 'समीक्षक मोड',
  'rv_pin': 'समीक्षक पिन',
  'rv_name': 'आपका नाम',
  'rv_on': 'समीक्षक मोड चालू है',
  'rv_off': 'समीक्षक मोड बंद है',
  'rv_bad': 'गलत पिन, या नाम नहीं भरा',
  'menu_help': 'मदद और सहायता',
  'help_title': 'मदद और सहायता',
  'help_intro':
      'समस्या बताएँ या सुझाव दें। आप गैलरी से स्क्रीनशॉट भी जोड़ सकते हैं।',
  'help_email_label': 'सहायता ईमेल',
  'help_issue': 'समस्या / दिक्कत',
  'help_issue_hint': 'क्या हुआ?',
  'help_suggestion': 'सुझाव',
  'help_suggestion_hint': 'आप क्या बेहतर करना चाहेंगे?',
  'help_attach_screenshot': 'स्क्रीनशॉट जोड़ें',
  'help_remove_screenshot': 'स्क्रीनशॉट हटाएँ',
  'help_description_required': 'समस्या बताएँ या सुझाव लिखें।',
  'help_not_provided': 'नहीं दिया गया',
  'help_subject': 'PALASH ऐप सहायता',
  'help_send': 'सहायता को ईमेल करें',
  'help_email_failed':
      'ईमेल ऐप नहीं खुला। जाँचें कि इस डिवाइस पर ईमेल ऐप सेट है।',
  'help_screenshot_failed': 'स्क्रीनशॉट नहीं चुना जा सका।',
};
