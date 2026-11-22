# PALASH Android app

The PALASH Flutter app provides Hindi/Santali classroom translation on Android. It combines a bundled dictionary with downloadable on-device ONNX inference and supports typed or spoken Hindi input.

## Requirements

- Flutter 3.29.x
- Dart SDK 3.3+
- Android SDK with API 24+ support
- A connected Android device or emulator
- Microphone permission and network access for speech and initial model setup

## Run

```bash
cd android_app
flutter pub get
flutter run
```

Open **Integration Demo** to use voice, typed text, translation, and speech playback.

## Translation behavior

The app uses a dictionary-first strategy:

1. Exact Hindi phrase lookup
2. Word-by-word dictionary lookup
3. ONNX neural-machine-translation fallback when the dictionary cannot fully translate the input

The model is downloaded on first use from the GitHub Release configured in `lib/services/model_manifest.dart`. Downloaded files are stored outside the bundled assets under the external storage or application support directory.

## Main features

- Continuous Hindi speech recognition with Vosk
- Typed Hindi input
- Hindi-to-Santali Ol Chiki output
- Hindi TTS playback for the Santali result
- Pause, stop, and earphone modes
- Echo filtering between microphone input and spoken output
- Model download/loading status
- ONNX and tokenizer test pages for development

## Assets

Configured app assets:

- `assets/dictionaries/hindi_santhali_500.csv`
- `assets/models/vosk-model-small-hi-0.22.zip`
- `assets/fonts/NotoSansOlChiki-Regular.ttf`

The Santali script is rendered with the bundled Noto Sans Ol Chiki font.

## Build

Create a debug build:

```bash
flutter build apk --debug
```

Create a release APK:

```bash
flutter build apk --release
```

Build output is written to `build/app/outputs/flutter-apk/`.

## Verify

```bash
flutter analyze
flutter test
```

## Limitations

- A dedicated Santali TTS voice is not included. Spoken output uses the device's Hindi voice and a pronunciation transliteration.
- Neural translation requires hosted model assets; dictionary-only translation remains available without them.
- The ONNX test page expects externally pushed model files under `/onnx_int8` and is primarily for development validation.
