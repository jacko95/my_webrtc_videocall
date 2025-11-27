import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:socket_io_client/socket_io_client.dart' as IO;
import 'package:permission_handler/permission_handler.dart';

void main() => runApp(const MyApp());

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: const VideoCallScreen(),
      theme: ThemeData(
        primarySwatch: Colors.blue,
        visualDensity: VisualDensity.adaptivePlatformDensity,
      ),
    );
  }
}

class VideoCallScreen extends StatefulWidget {
  const VideoCallScreen({super.key});

  @override
  State<VideoCallScreen> createState() => _VideoCallScreenState();
}

class _VideoCallScreenState extends State<VideoCallScreen> {
  RTCPeerConnection? _peerConnection;
  late IO.Socket _socket;
  final RTCVideoRenderer _localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer _remoteRenderer = RTCVideoRenderer();
  MediaStream? _localStream;
  bool _isConnected = false;
  bool _isCallActive = false;
  bool _isMuted = false;

  final Map<String, dynamic> _iceConfig = {
    'iceServers': [
      {'urls': 'stun:stun.l.google.com:19302'},
    ]
  };

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _initialize() async {
    await _initRenderers();
    await _checkPermissions();
    _initSocket();
  }

  Future<void> _initRenderers() async {
    await _localRenderer.initialize();
    await _remoteRenderer.initialize();
  }

  Future<void> _checkPermissions() async {
    final status = await [Permission.camera, Permission.microphone].request();
    if (!status[Permission.camera]!.isGranted ||
        !status[Permission.microphone]!.isGranted) {
      throw Exception('Permissions not granted');
    }
  }

  void _initSocket() {
    _socket = IO.io('http://192.168.1.220:3000', <String, dynamic>{
      'transports': ['websocket'],
      'autoConnect': true,
      'reconnection': true,
      'reconnectionAttempts': 5,
      'reconnectionDelay': 1000,
    });

    _socket.onConnect((_) {
      _createPeerConnection();
      setState(() => _isConnected = true);
    });

    _socket.on('offer', _handleRemoteOffer);
    _socket.on('answer', _handleRemoteAnswer);
    _socket.on('candidate', _handleIceCandidate);
    _socket.onDisconnect((_) => setState(() => _isConnected = false));
  }

  Future<void> _createPeerConnection() async {
    try {
      _peerConnection = await createPeerConnection(_iceConfig);

      _peerConnection!
        ..onIceCandidate = _handleLocalIceCandidate
        ..onAddStream = _handleRemoteStream
        ..onIceConnectionState = _handleIceStateChange
        ..onSignalingState = _handleSignalingState;

      await _startLocalMedia();
    } catch (e) {
      print('PeerConnection error: $e');
    }
  }

  Future<void> _startLocalMedia() async {
    try {
      _localStream = await navigator.mediaDevices.getUserMedia({
        'audio': {'echoCancellation': true, 'noiseSuppression': true},
        'video': {
          'width': 640,
          'height': 480,
          'frameRate': 30,
        }
      });

      _localRenderer.srcObject = _localStream;
      _addLocalTracks();
    } catch (e) {
      print('Media error: $e');
    }
  }

  void _addLocalTracks() {
    _localStream!.getTracks().forEach((track) {
      _peerConnection!.addTrack(track, _localStream!);
    });
  }

  Future<void> _initiateCall() async {
    try {
      final offer = await _peerConnection!.createOffer({
        'mandatory': {
          'OfferToReceiveAudio': true,
          'OfferToReceiveVideo': true,
        },
        'optional': [],
      });

      await _peerConnection!.setLocalDescription(offer);
      _socket.emit('offer', offer.toMap());
      setState(() => _isCallActive = true);
    } catch (e) {
      print('Call error: $e');
    }
  }

  Future<void> _handleRemoteOffer(dynamic data) async {
    try {
      await _peerConnection!.setRemoteDescription(
        RTCSessionDescription(data['sdp'], data['type']),
      );

      final answer = await _peerConnection!.createAnswer();
      await _peerConnection!.setLocalDescription(answer);
      _socket.emit('answer', answer.toMap());
    } catch (e) {
      print('Offer error: $e');
    }
  }

  Future<void> _handleRemoteAnswer(dynamic data) async {
    try {
      await _peerConnection!.setRemoteDescription(
        RTCSessionDescription(data['sdp'], data['type']),
      );
    } catch (e) {
      print('Answer error: $e');
    }
  }

  void _handleLocalIceCandidate(RTCIceCandidate? candidate) {
    if (candidate != null) {
      _socket.emit('candidate', {
        'candidate': candidate.candidate,
        'sdpMid': candidate.sdpMid,
        'sdpMLineIndex': candidate.sdpMLineIndex,
      });
    }
  }

  Future<void> _handleIceCandidate(dynamic data) async {
    try {
      await _peerConnection!.addCandidate(RTCIceCandidate(
        data['candidate'],
        data['sdpMid'],
        data['sdpMLineIndex'],
      ));
    } catch (e) {
      print('Candidate error: $e');
    }
  }

  void _handleRemoteStream(MediaStream stream) {
    if (!mounted) return;
    setState(() {
      _remoteRenderer.srcObject = stream;
      _isCallActive = true;
    });
  }

  void _handleIceStateChange(RTCIceConnectionState state) {
    print('ICE State: $state');
    if (state == RTCIceConnectionState.RTCIceConnectionStateDisconnected) {
      _resetCall();
    }
  }

  void _handleSignalingState(RTCSignalingState state) {
    print('Signaling State: $state');
  }

  void _toggleMute() {
    setState(() {
      _isMuted = !_isMuted;
      _localStream!.getAudioTracks().forEach((track) => track.enabled = !_isMuted);
    });
  }

  void _resetCall() {
    if (!mounted) return;
    setState(() {
      _isCallActive = false;
      _remoteRenderer.srcObject = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isConnected ? 'Online 🟢' : 'Offline 🔴'),
        centerTitle: true,
      ),
      body: Column(
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: RTCVideoView(_remoteRenderer),
            ),
          ),
          Expanded(
            child: Stack(
              alignment: Alignment.bottomRight,
              children: [
                Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: RTCVideoView(_localRenderer),
                ),
                Padding(
                  padding: const EdgeInsets.all(20.0),
                  child: FloatingActionButton(
                    onPressed: _isConnected && !_isCallActive
                        ? _initiateCall
                        : null,
                    child: Icon(
                      _isCallActive ? Icons.videocam : Icons.videocam_off,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _socket.disconnect();
    _peerConnection?.dispose();
    _localRenderer.dispose();
    _remoteRenderer.dispose();
    _localStream?.dispose();
    super.dispose();
  }
}