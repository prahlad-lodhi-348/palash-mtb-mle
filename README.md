# PALASH MTB-MLE

PALASH is a Mother Tongue-Based Multilingual Education prototype for Hindi-speaking classrooms that translates to Santali (Ol Chiki). It combines a verified classroom phrase dictionary, on-device machine translation, Hindi speech recognition, and text-to-speech.

## Supported workflow

1. A user speaks Hindi or types Hindi text.
2. The app tries an exact or word-by-word match from the bundled Hindi-to-Santali dictionary.
3. For phrases that are not fully covered by the dictionary, the app falls back to the downloaded INT8 ONNX IndicTrans2 model.
4. The Santali result is shown in Ol Chiki script.
5. The app sends a Devanagari transliteration to the device's Hindi TTS voice. It does not require a server for translation after model setup.

## Features

- Offline-first Hindi-to-Santali translation
- Dictionary-first translation with confidence and unknown-word handling
- Local speech-to-text using Vosk's small Hindi model
- Local INT8 ONNX translation using IndicTrans2
- Text-to-speech through the Android device's Hindi voice
- Echo/feedback suppression, pause, stop, and earphone listening controls
- Ol Chiki font support
- First-launch download and resumable storage of model artifacts

## Repository structure

| Path | Purpose |
| --- | --- |
| `android_app/` | Flutter Android application |
| `android_app/lib/services/` | Dictionary, Vosk STT, TTS, model download, tokenizer, and ONNX inference |
| `android_app/assets/dictionaries/` | Bundled Hindi/Santali classroom phrases |
| `android_app/assets/models/` | Bundled Vosk Hindi speech model archive |
| `nlp_models/` | PyTorch feasibility tests, ONNX export, quantization, and ONNX verification |
| `docs/` | Project documentation area |
| `worksheet_generator/` | Reserved for worksheet and PDF generation |

## Technology

- Flutter and Dart
- Android SDK 24+, with Java 17 compilation
- Vosk for Hindi speech recognition
- IndicTrans2 for Hindi-to-Santali neural machine translation
- ONNX Runtime for on-device inference
- Python 3.11, PyTorch, Transformers, SentencePiece, and IndicTransToolkit for model preparation
- Docker for reproducible model-export tooling

## Run the Android app

### Prerequisites

- Flutter 3.29.x
- Dart 3.3 or newer
- Android Studio or Android SDK command-line tools
- An Android device or emulator with API 24+

### Start

```bash
cd android_app
flutter pub get
flutter run
```

Open **Integration Demo** from the home screen. The app requests microphone permission when listening starts.

The app downloads the ONNX encoder, decoder graphs, and tokenizer assets from the configured GitHub Release on first use. Wi-Fi is recommended for the initial download.

## Build model assets

Model preparation requires a Hugging Face access token with access to `ai4bharat/indictrans2-indic-indic-dist-320M`.

Create a local `.env` file in the repository root:

```dotenv
HF_TOKEN=hf_your_token
```

Do not commit the token.

Export, verify, and quantize the model:

```bash
docker compose run --rm nlp python nlp_models/export_onnx_indictrans2.py
docker compose run --rm nlp python nlp_models/test_onnx_indictrans2.py
docker compose run --rm nlp python nlp_models/quantize_indictrans2.py
docker compose run --rm -e ONNX_DIR=nlp_models/onnx_export_int8 \
  nlp python nlp_models/test_onnx_indictrans2.py
```

The generated artifacts are written to:

- `nlp_models/onnx_export/` for FP32 graphs
- `nlp_models/onnx_export_int8/` for quantized graphs

The quantized model is about 500 MB across its three ONNX graphs and is not intended to be committed or copied directly into the repository. The app manifest points to hosted release assets.

## Tests

Run the Flutter test suite:

```bash
cd android_app
flutter test
```

Run static analysis:

```bash
cd android_app
flutter analyze
```

The Python pipeline includes:

- `nlp_models/test_indictrans2_hi_sat.py` — PyTorch feasibility and latency check
- `nlp_models/test_onnx_indictrans2.py` — ONNX output and generation verification

## Current limitations

- Santali TTS is approximated with the device's Hindi voice; pronunciation is not authoritative and a Santali voice is required for correct native speech.
- The bundled dictionary is a prototype classroom vocabulary set, not a complete Santali dictionary.
- `worksheet_generator/` and `docs/` are placeholders in the current repository.
- Neural translation quality and latency depend on the selected device and the downloaded model.
