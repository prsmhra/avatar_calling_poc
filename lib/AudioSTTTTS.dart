import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';

class AudioSTTTTS {
  static const String LOG_TAG = "[AVATAR_WEBRTC]";

  final stt.SpeechToText speech = stt.SpeechToText();
  final FlutterTts tts = FlutterTts();

  String _currentLanguage = "en-US";
  bool _isListening = false;
  bool _isRestarting = false;
  String _lastProcessedText = '';
  Function(String)? _onTextCallback;
  String? _localeId;

  Future<void> speak(String text, {String? languageCode}) async {
    final lang = languageCode ?? _currentLanguage;

    print('$LOG_TAG 🔊 TTS Speak | lang=$lang | text="$text"');

    await tts.setLanguage(lang);
    await tts.setPitch(1.0);
    await tts.setSpeechRate(0.5);
    await tts.speak(text);
  }

  Future<void> startListening(
    Function(String) onText, {
    String? localeId,
  }) async {
    if (_isListening) {
      print('$LOG_TAG ⚠️ STT already listening');
      return;
    }

    print('$LOG_TAG 🎤 Initializing STT');

    bool available = await speech.initialize(
      onStatus: (status) {
        print('$LOG_TAG 📡 Speech status: $status');

        // When speech recognition stops, restart it automatically
        if (status == 'done' || status == 'notListening') {
          if (_isListening && !_isRestarting) {
            print('$LOG_TAG 🔄 Restarting listening...');
            _restartListening();
          }
        }
      },
      onError: (error) {
        print('$LOG_TAG ⚠️ Speech error: ${error.errorMsg}');

        // Ignore client errors (happens during restart)
        if (error.errorMsg == 'error_client') {
          return;
        }

        // Restart on other errors
        if (_isListening && !_isRestarting) {
          print('$LOG_TAG 🔄 Restarting after error...');
          _restartListening(delayMs: 500);
        }
      },
    );

    if (!available) {
      print('$LOG_TAG ❌ Speech recognition not available');
      return;
    }

    _isListening = true;
    _lastProcessedText = '';
    _onTextCallback = onText;
    _localeId = localeId;

    await _startListeningSession();
  }

  Future<void> _restartListening({int delayMs = 300}) async {
    if (_isRestarting || !_isListening) return;

    _isRestarting = true;
    print('$LOG_TAG 🔁 Restarting STT session');

    if (speech.isListening) {
      await speech.stop();
    }

    await Future.delayed(Duration(milliseconds: delayMs));

    _isRestarting = false;

    if (_isListening && _onTextCallback != null) {
      await _startListeningSession();
    }
  }

  Future<void> _startListeningSession() async {
    if (!_isListening || _onTextCallback == null || _isRestarting) return;

    if (speech.isListening) {
      await speech.stop();
      await Future.delayed(Duration(milliseconds: 100));
    }

    try {
      print('$LOG_TAG 🎙️ Starting listening session');

      await speech.listen(
        onResult: (result) {
          String recognizedText = result.recognizedWords.trim();
          if (recognizedText.isEmpty) return;

          if (result.finalResult) {
            if (recognizedText != _lastProcessedText) {
              print('$LOG_TAG ✅ Final result: $recognizedText');
              _lastProcessedText = recognizedText;
              _onTextCallback!(recognizedText);
            }
          } else {
            print('$LOG_TAG 📝 Partial: $recognizedText');
          }
        },
        localeId: _localeId,
        listenOptions: stt.SpeechListenOptions(
          listenMode: stt.ListenMode.confirmation,
          partialResults: true,
          onDevice: true,
          cancelOnError: false,
          autoPunctuation: true,
          enableHapticFeedback: false,
        ),
      );
    } catch (e) {
      print('$LOG_TAG ❌ Error starting session: $e');
      _isRestarting = false;

      if (_isListening && _onTextCallback != null) {
        await Future.delayed(Duration(milliseconds: 1000));
        if (_isListening && !_isRestarting) {
          await _startListeningSession();
        }
      }
    }
  }

  Future<void> stopListening() async {
    if (!_isListening) return;

    print('$LOG_TAG 🛑 Stopping continuous listening');

    _isListening = false;
    _isRestarting = false;
    _lastProcessedText = '';
    _onTextCallback = null;
    _localeId = null;

    if (speech.isListening) {
      await speech.stop();
    }
  }

  void setLanguage(String languageCode) {
    _currentLanguage = languageCode;
    print('$LOG_TAG 🌐 Language set to $_currentLanguage');
  }

  bool get isListening => _isListening;

  Future<void> dispose() async {
    print('$LOG_TAG 🧹 Disposing AudioSTTTTS');

    await tts.stop();
    _isListening = false;
    _isRestarting = false;
    _onTextCallback = null;

    if (speech.isListening) {
      await speech.stop();
    }
  }
}
