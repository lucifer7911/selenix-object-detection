import 'dart:io';
import 'dart:ui';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:tflite_v2/tflite_v2.dart';

late List<CameraDescription> cameras;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  /// Safe camera fetch (emulator may fail)
  try {
    cameras = await availableCameras();
  } catch (e) {
    cameras = [];
    debugPrint("No cameras available: $e");
  }

  runApp(const MyApp());
}

const String ssd = "SSD MobileNet";
const String yolo = "Tiny YOLOv2";

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0A0E27),
        primaryColor: const Color(0xFF00FFFF),
      ),
      home: const TfliteHome(),
    );
  }
}

class TfliteHome extends StatefulWidget {
  const TfliteHome({super.key});

  @override
  State<TfliteHome> createState() => _TfliteHomeState();
}

class _TfliteHomeState extends State<TfliteHome> with TickerProviderStateMixin {
  String _model = ssd;

  CameraController? _cameraController;
  FlutterTts flutterTts = FlutterTts();

  File? _image;
  List? _recognitions;

  bool _isDetecting = false;
  String _lastSpoken = "";
  bool _liveMode = true;
  int _frameCount = 0; // Frame skipping counter
  
  late AnimationController _glowController;
  late Animation<double> _glowAnimation;

  @override
  void initState() {
    super.initState();
    
    // Initialize glow animation
    _glowController = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    )..repeat(reverse: true);
    
    _glowAnimation = Tween<double>(begin: 0.3, end: 1.0).animate(
      CurvedAnimation(parent: _glowController, curve: Curves.easeInOut),
    );
    
    loadModel().then((_) => initCamera());
  }

  /// LOAD MODEL
  Future<void> loadModel() async {
    await Tflite.close();

    await Tflite.loadModel(
      model: "assets/tflite/ssd_mobilenet.tflite",
      labels: "assets/tflite/ssd_mobilenet.txt",
    );
  }

  /// INITIALIZE CAMERA (OPTIMIZED FOR EMULATOR)
  Future<void> initCamera() async {
    if (cameras.isEmpty) {
      debugPrint("No camera found → switching to gallery mode");
      _liveMode = false;
      setState(() {});
      return;
    }

    try {
      _cameraController = CameraController(
        cameras.first,
        ResolutionPreset.low, // REDUCED from medium for better emulator performance
        enableAudio: false,
      );

      // Add timeout for emulator compatibility
      await _cameraController!.initialize().timeout(
        const Duration(seconds: 5),
        onTimeout: () {
          debugPrint("Camera initialization timeout → switching to gallery mode");
          throw Exception("Camera timeout");
        },
      );

      await _cameraController!.startImageStream((CameraImage img) {
        _frameCount++;
        
        // FRAME SKIPPING: Process every 4th frame to reduce lag
        if (_frameCount % 4 == 0 && !_isDetecting) {
          _isDetecting = true;
          runModelOnFrame(img);
        }
      });

      if (mounted) setState(() {});
    } catch (e) {
      debugPrint("Camera failed → fallback to gallery: $e");
      _liveMode = false;
      if (mounted) setState(() {});
    }
  }

  /// RUN MODEL ON LIVE FRAME (OPTIMIZED)
  Future<void> runModelOnFrame(CameraImage image) async {
    try {
      var recognitions = await Tflite.detectObjectOnFrame(
        bytesList: image.planes.map((p) => p.bytes).toList(),
        imageHeight: image.height,
        imageWidth: image.width,
        model: "SSDMobileNet",
        threshold: 0.5, // Increased from 0.4 for better accuracy
        numResultsPerClass: 1,
        asynch: true,
      );

      if (recognitions != null && recognitions.isNotEmpty) {
        if (mounted) {
          setState(() {
            _recognitions = recognitions;
          });
        }
        speakDetection(recognitions);
      }
    } catch (e) {
      debugPrint("Detection error: $e");
    }

    _isDetecting = false;
  }

  /// VOICE FEEDBACK (DEBOUNCED)
  Future<void> speakDetection(List recognitions) async {
    if (recognitions.isEmpty) return;

    String detected = recognitions[0]["detectedClass"];

    if (_lastSpoken == detected) return;
    _lastSpoken = detected;

    try {
      await flutterTts.stop();
      await flutterTts.setSpeechRate(0.45);
      await flutterTts.setPitch(1.0);
      await flutterTts.speak("$detected detected");
    } catch (e) {
      debugPrint("TTS error: $e");
    }
  }

  /// GALLERY IMAGE DETECTION
  Future<void> selectFromImagePicker() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (picked == null) return;

    File image = File(picked.path);

    var recognitions = await Tflite.detectObjectOnImage(
      path: image.path,
      model: "SSDMobileNet",
      threshold: 0.4,
    );

    setState(() {
      _image = image;
      _recognitions = recognitions;
      _liveMode = false;
    });
  }

  /// DRAW NEON GLOWING BOXES
  List<Widget> renderLiveBoxes() {
    if (_recognitions == null) return [];

    return _recognitions!.map<Widget>((re) {
      return AnimatedPositioned(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
        left: re["rect"]["x"] * MediaQuery.of(context).size.width,
        top: re["rect"]["y"] * MediaQuery.of(context).size.height,
        width: re["rect"]["w"] * MediaQuery.of(context).size.width,
        height: re["rect"]["h"] * MediaQuery.of(context).size.height,
        child: AnimatedBuilder(
          animation: _glowAnimation,
          builder: (context, child) {
            return Container(
              decoration: BoxDecoration(
                border: Border.all(
                  color: const Color(0xFF00FFFF),
                  width: 2.5,
                ),
                borderRadius: BorderRadius.circular(12),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF00FFFF).withOpacity(_glowAnimation.value * 0.6),
                    blurRadius: 15,
                    spreadRadius: 3,
                  ),
                  BoxShadow(
                    color: const Color(0xFFB026FF).withOpacity(_glowAnimation.value * 0.3),
                    blurRadius: 25,
                    spreadRadius: 1,
                  ),
                ],
              ),
              child: Align(
                alignment: Alignment.topLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        const Color(0xFF00FFFF).withOpacity(0.9),
                        const Color(0xFFB026FF).withOpacity(0.9),
                      ],
                    ),
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(10),
                      bottomRight: Radius.circular(10),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF00FFFF).withOpacity(0.5),
                        blurRadius: 8,
                      ),
                    ],
                  ),
                  child: Text(
                    re["detectedClass"].toString().toUpperCase(),
                    style: GoogleFonts.rajdhani(
                      color: Colors.black,
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      letterSpacing: 1.2,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );
    }).toList();
  }

  @override
  void dispose() {
    _glowController.dispose();
    _cameraController?.dispose();
    flutterTts.stop();
    Tflite.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(70),
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                const Color(0xFF0A0E27).withOpacity(0.95),
                const Color(0xFF1A1E3F).withOpacity(0.85),
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF00FFFF).withOpacity(0.2),
                blurRadius: 20,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            centerTitle: true,
            title: AnimatedBuilder(
              animation: _glowAnimation,
              builder: (context, child) {
                return ShaderMask(
                  shaderCallback: (bounds) => LinearGradient(
                    colors: [
                      const Color(0xFF00FFFF),
                      const Color(0xFFB026FF),
                      const Color(0xFFFF006E),
                    ],
                  ).createShader(bounds),
                  child: Text(
                    "SELENIX",
                    style: GoogleFonts.orbitron(
                      fontSize: 32,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 4,
                      color: Colors.white,
                      shadows: [
                        Shadow(
                          color: const Color(0xFF00FFFF).withOpacity(_glowAnimation.value),
                          blurRadius: 20,
                        ),
                        Shadow(
                          color: const Color(0xFFB026FF).withOpacity(_glowAnimation.value * 0.7),
                          blurRadius: 30,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(1),
              child: Container(
                height: 1,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Colors.transparent,
                      const Color(0xFF00FFFF).withOpacity(0.6),
                      const Color(0xFFB026FF).withOpacity(0.6),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      floatingActionButton: AnimatedBuilder(
        animation: _glowAnimation,
        builder: (context, child) {
          return Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF00FFFF).withOpacity(_glowAnimation.value * 0.6),
                  blurRadius: 20,
                  spreadRadius: 5,
                ),
                BoxShadow(
                  color: const Color(0xFFB026FF).withOpacity(_glowAnimation.value * 0.4),
                  blurRadius: 30,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: FloatingActionButton(
              onPressed: selectFromImagePicker,
              backgroundColor: const Color(0xFF1A1E3F),
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    colors: [
                      const Color(0xFF00FFFF).withOpacity(0.3),
                      const Color(0xFFB026FF).withOpacity(0.3),
                    ],
                  ),
                ),
                child: const Icon(
                  Icons.photo_library,
                  color: Color(0xFF00FFFF),
                  size: 28,
                ),
              ),
            ),
          );
        },
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              const Color(0xFF0A0E27),
              const Color(0xFF1A1E3F),
              const Color(0xFF0A0E27),
            ],
            stops: const [0.0, 0.5, 1.0],
          ),
        ),
        child: _liveMode
            ? (_cameraController == null || !_cameraController!.value.isInitialized
                ? _buildLoadingScreen()
                : Stack(
                    children: [
                      // Camera Preview with rounded corners
                      Positioned.fill(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(0),
                          child: CameraPreview(_cameraController!),
                        ),
                      ),
                      // Neon overlay gradient
                      Positioned.fill(
                        child: Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                const Color(0xFF00FFFF).withOpacity(0.05),
                                Colors.transparent,
                                const Color(0xFFB026FF).withOpacity(0.05),
                              ],
                            ),
                          ),
                        ),
                      ),
                      // Detection boxes
                      ...renderLiveBoxes(),
                      // Status indicator
                      Positioned(
                        top: 90,
                        left: 20,
                        child: _buildStatusIndicator(),
                      ),
                    ],
                  ))
            : (_image == null
                ? _buildNoImageScreen()
                : Stack(
                    children: [
                      Positioned.fill(
                        child: Image.file(_image!, fit: BoxFit.contain),
                      ),
                      ...renderLiveBoxes(),
                    ],
                  )),
      ),
    );
  }

  Widget _buildLoadingScreen() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          AnimatedBuilder(
            animation: _glowAnimation,
            builder: (context, child) {
              return Container(
                width: 100,
                height: 100,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF00FFFF).withOpacity(_glowAnimation.value * 0.6),
                      blurRadius: 40,
                      spreadRadius: 10,
                    ),
                  ],
                ),
                child: CircularProgressIndicator(
                  strokeWidth: 3,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    Color.lerp(
                      const Color(0xFF00FFFF),
                      const Color(0xFFB026FF),
                      _glowAnimation.value,
                    )!,
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 30),
          ShaderMask(
            shaderCallback: (bounds) => LinearGradient(
              colors: [
                const Color(0xFF00FFFF),
                const Color(0xFFB026FF),
              ],
            ).createShader(bounds),
            child: Text(
              "INITIALIZING SELENIX",
              style: GoogleFonts.orbitron(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                letterSpacing: 2,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoImageScreen() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.image_not_supported,
            size: 80,
            color: const Color(0xFF00FFFF).withOpacity(0.5),
          ),
          const SizedBox(height: 20),
          Text(
            "NO IMAGE SELECTED",
            style: GoogleFonts.rajdhani(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: const Color(0xFF00FFFF),
              letterSpacing: 2,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusIndicator() {
    return AnimatedBuilder(
      animation: _glowAnimation,
      builder: (context, child) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFF0A0E27).withOpacity(0.8),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: const Color(0xFF00FFFF).withOpacity(0.5),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF00FFFF).withOpacity(_glowAnimation.value * 0.3),
                blurRadius: 15,
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF00FFFF),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF00FFFF).withOpacity(0.8),
                      blurRadius: 8,
                      spreadRadius: 2,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                "SCANNING",
                style: GoogleFonts.rajdhani(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: const Color(0xFF00FFFF),
                  letterSpacing: 1.5,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
