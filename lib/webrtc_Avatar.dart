import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:google_mlkit_translation/google_mlkit_translation.dart';
import 'package:webrtc/SignalingService.dart';
import '../LocalTranslator.dart';

const String LOG_TAG = "[AVATAR_WEBRTC]"; // 🔥 unified custom logging tag

class TranslationMessage {
  final String text;
  final String languageCode;
  final int timestamp;

  TranslationMessage({
    required this.text,
    required this.languageCode,
    required this.timestamp,
  });

  Map<String, dynamic> toJson() => {
        'text': text,
        'languageCode': languageCode,
        'timestamp': timestamp,
      };

  factory TranslationMessage.fromJson(Map<String, dynamic> json) {
    return TranslationMessage(
      text: json['text'] as String,
      languageCode: json['languageCode'] as String,
      timestamp: json['timestamp'] as int,
    );
  }
}

class webrtc_Avatar {
  RTCPeerConnection? _peerConnection;
  MediaStream? _localStream;

  RTCDataChannel? textChannel;
  Function(TranslationMessage)? onTranslationReceived;

  RTCDataChannel? avatarDataChannel;
  Function(Uint8List)? onAvatarFrameReceived;

  SignalingService? signaling;

  Function(String)? onLocalTranslation;

  final LocalTranslator translator = LocalTranslator();

  String receivedTranslatedText = '';

  TranslateLanguage primaryLang = TranslateLanguage.english;
  TranslateLanguage secondaryLang = TranslateLanguage.hindi;

  void attachSignaling(SignalingService service) {
    signaling = service;
  }


  Future<void> init() async {
    await _initPeerConnection();
    await _initLocalMedia();
    _createDataChannel();
    print("$LOG_TAG Init completed");
  }

  Future<void> _initPeerConnection() async {
    final config = {
      'iceServers': [
        {'urls': 'stun:stun.l.google.com:19302'},
        {
          'urls': ['turn:relay1.expressturn.com:3480'],
          'username': '000000002076490292',
          'credential': 'xeVMl4/BdaroVSZzietZyc4Swu4=',
        },
      ],
    };

    _peerConnection = await createPeerConnection(config);
    print("$LOG_TAG PeerConnection created");

    _peerConnection!.onIceCandidate = (candidate) {
      print("$LOG_TAG ICE candidate → ${candidate.candidate}");
      signaling?.send({
        'type': 'ice',
        'candidate': candidate.candidate,
        'sdpMid': candidate.sdpMid,
        'sdpMLineIndex': candidate.sdpMLineIndex,
      });
    };

    _peerConnection!.onDataChannel = (RTCDataChannel channel) {
      print("$LOG_TAG Remote DataChannel opened → ${channel.label}");

      if (channel.label == 'avatarChannel') {
        avatarDataChannel = channel;
        avatarDataChannel!.onMessage = (RTCDataChannelMessage message) {
          final bytes = base64Decode(message.text);
          onAvatarFrameReceived?.call(bytes);
        };
      } else if (channel.label == 'textChannel') {
        textChannel = channel;
        _setupTextChannelListener();
      }
    };
  }

  Future<void> _initLocalMedia() async {
    final constraints = {'audio': true, 'video': false};
    _localStream = await navigator.mediaDevices.getUserMedia(constraints);
    print("$LOG_TAG Local media stream initialized");

    _localStream?.getTracks().forEach((track) {
      print("$LOG_TAG Local track added → ${track.kind}");
      _peerConnection?.addTrack(track, _localStream!);
    });
  }

  void _createDataChannel() async {
    avatarDataChannel = await _peerConnection!.createDataChannel(
      'avatarChannel',
      RTCDataChannelInit()
        ..ordered = true
        ..maxRetransmits = 30,
    );
    print("$LOG_TAG Created DataChannel → avatarChannel");

    avatarDataChannel!.onMessage = (RTCDataChannelMessage message) {
      final bytes = base64Decode(message.text);
      onAvatarFrameReceived?.call(bytes);
    };

    textChannel = await _peerConnection!.createDataChannel(
      'textChannel',
      RTCDataChannelInit()..ordered = true,
    );
    print("$LOG_TAG Created DataChannel → textChannel");

    _setupTextChannelListener();
  }

  void _setupTextChannelListener() {
    if (textChannel == null) return;
    print("$LOG_TAG Text channel listener set");

    textChannel!.onMessage = (RTCDataChannelMessage message) {
      try {
        final json = jsonDecode(message.text) as Map<String, dynamic>;
        final translationMsg = TranslationMessage.fromJson(json);
        
        onTranslationReceived?.call(translationMsg);
      } catch (e) {
        print("$LOG_TAG Error parsing translation message: $e");
      }
    };
  }

void sendTranslation(String text, String languageCode) {
  // 1️⃣ Channel must exist
  if (textChannel == null) {
    print('⚠️ Text channel is NULL');
    return;
  }

  // Function to actually send the message
  void _send() {
    final message = TranslationMessage(
      text: text,
      languageCode: languageCode,
      timestamp: DateTime.now().millisecondsSinceEpoch,
    );
    final json = jsonEncode(message.toJson());
    textChannel!.send(RTCDataChannelMessage(json));
    print('📤 Sent translation: $text [$languageCode]');
  }

  // 2️⃣ If channel is already open → send message immediately
  if (textChannel!.state == RTCDataChannelState.RTCDataChannelOpen) {
    _send();
    return;
  }

  // 3️⃣ If channel not open → wait for it and then send
  print('⏳ Text channel not open — pending message until channel opens...');

  textChannel!.onDataChannelState = (state) {
    print('🔌 Text channel state changed → $state');
    if (state == RTCDataChannelState.RTCDataChannelOpen) {
      print('🟢 Text channel is now open — sending pending translation');
      _send();
    }
  };
}

  void sendAvatarFrame(Uint8List frameBytes) {
    if (avatarDataChannel != null &&
        avatarDataChannel!.state == RTCDataChannelState.RTCDataChannelOpen) {
      avatarDataChannel!.send(
        RTCDataChannelMessage(base64Encode(frameBytes)),
      );
    }
  }

  Future<String> makeOffer() async {
    final offer = await _peerConnection!.createOffer();
    await _peerConnection!.setLocalDescription(offer);
    signaling?.send({'type': 'offer', 'sdp': offer.sdp});
    return offer.sdp!;
  }

  Future<String> makeAnswer() async {
    final answer = await _peerConnection!.createAnswer();
    await _peerConnection!.setLocalDescription(answer);
    signaling?.send({'type': 'answer', 'sdp': answer.sdp});
    return answer.sdp!;
  }

  Future<void> setRemoteDescription(String sdp, String type) async {
    if (!isValidSdp(sdp)) return;
    await _peerConnection!.setRemoteDescription(
      RTCSessionDescription(sdp, type),
    );
  }

  Future<void> addIceCandidate(
    String candidate,
    String? sdpMid,
    int? sdpMLineIndex,
  ) async {
    await _peerConnection!.addCandidate(
      RTCIceCandidate(candidate, sdpMid, sdpMLineIndex),
    );
  }

  bool isValidSdp(String sdp) =>
      sdp.trim().isNotEmpty && sdp.startsWith('v=0');

  Future<void> dispose() async {
    avatarDataChannel?.close();
    textChannel?.close();
    await _localStream?.dispose();
    await _peerConnection?.close();
    _peerConnection = null;
    translator.dispose();
    print("$LOG_TAG Disposed");
  }
}
