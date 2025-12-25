import 'dart:io';
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'; // For RenderRepaintBoundary
import 'package:video_player/video_player.dart';
import 'package:file_selector/file_selector.dart';
import 'services/windows_pose_service.dart';
import 'painters/pose_painter.dart';

class VideoAnalysisPage extends StatefulWidget {
  const VideoAnalysisPage({super.key});

  @override
  State<VideoAnalysisPage> createState() => _VideoAnalysisPageState();
}

class _VideoAnalysisPageState extends State<VideoAnalysisPage> {
  // Services
  final WindowsPoseService _poseService = WindowsPoseService();
  VideoPlayerController? _videoController;
  final GlobalKey _videoKey = GlobalKey(); // Key for RepaintBoundary

  // State
  String? _videoPath;
  bool _isAnalyzing = false;
  double _analysisProgress = 0.0;

  String _status = "請先選擇影片與動作，然後開始分析";
  double _volume = 1.0; // Volume state

  // Action Selection
  final List<String> _actions = [
    '選擇動作',
    '深蹲',
    '硬舉',
    '臥推',
    '伏地挺身',
    '引體向上',
    '肩推',
    '側平舉',
    '二頭彎舉',
    '三頭下壓',
    '捲腹',
  ];
  String _selectedAction = '選擇動作';

  // Analysis Results: Map<TimestampMs, Map<String, dynamic>>
  final Map<int, Map<String, dynamic>> _analysisResults = {};

  // Current display data
  List<List<double>>? _currentKeypoints;
  String _currentFeedback = "";
  Color _currentFeedbackColor = Colors.white;
  String _currentLabel = "";
  Map<String, double> _currentAngles = {};

  // Angle Configurations (Min, Max, BestMin, BestMax)
  // Maps: Exercise Label -> { Angle Name -> [Min, Max, GreenMin, GreenMax] }
  static const Map<String, Map<String, List<double>>> _angleConfigs = {
    '深蹲': {
      'knee': [0, 180, 0, 100],
      'hip': [0, 180, 0, 165],
    },
    'squat': {
      // English alias
      'knee': [0, 180, 0, 100],
      'hip': [0, 180, 0, 165],
    },
    '硬舉': {
      'hip': [0, 180, 0, 120],
      'knee': [0, 180, 140, 180],
    },
    'deadlift': {
      // English alias
      'hip': [0, 180, 0, 120],
      'knee': [0, 180, 140, 180],
    },
    '臥推': {
      'elbow': [0, 180, 0, 90],
    },
    'bench_press': {
      // English alias
      'elbow': [0, 180, 0, 90],
    },
    '伏地挺身': {
      'elbow': [0, 180, 0, 90],
    },
    'push_up': {
      // English alias
      'elbow': [0, 180, 0, 90],
    },
    '肩推': {
      'elbow': [0, 180, 90, 180],
    },
    'shoulder_press': {
      'elbow': [0, 180, 90, 180],
    },
    '引體向上': {
      'elbow': [0, 180, 0, 175], // Pull hard
      'body': [0, 180, 140, 180], // Keep straight
    },
    'pull_up': {
      'elbow': [0, 180, 0, 175],
      'body': [0, 180, 140, 180],
    },
    '側平舉': {
      'shoulder': [0, 180, 20, 90], // Lift range
      'elbow': [0, 180, 140, 175], // Slight bend
    },
    'lateral_raise': {
      'shoulder': [0, 180, 20, 90],
      'elbow': [0, 180, 140, 175],
    },
    '二頭彎舉': {
      'elbow': [0, 180, 40, 170], // Full range
      'shoulder': [0, 180, 0, 30], // Stable
    },
    'curl': {
      'elbow': [0, 180, 40, 170],
      'shoulder': [0, 180, 0, 30],
    },
    '三頭下壓': {
      'elbow': [0, 180, 90, 170],
      'shoulder': [0, 180, 0, 30],
    },
    'tricep_extension': {
      'elbow': [0, 180, 90, 170],
      'shoulder': [0, 180, 0, 30],
    },
    'tricep_pushdown': {
      'elbow': [0, 180, 90, 170],
      'shoulder': [0, 180, 0, 30],
    },
    '捲腹': {
      'hip': [0, 180, 0, 120], // Crunch
      'neck': [0, 180, 100, 180], // Safe neck
    },
    'crunch': {
      'hip': [0, 180, 0, 120],
      'neck': [0, 180, 100, 180],
    },
  };

  @override
  void initState() {
    super.initState();
    _initializeService();
  }

  Future<void> _initializeService() async {
    await _poseService.initialize();
  }

  @override
  void dispose() {
    _videoController?.dispose();
    _poseService.dispose();
    super.dispose();
  }

  Future<void> _pickVideo() async {
    const XTypeGroup typeGroup = XTypeGroup(
      label: 'videos',
      extensions: <String>['mp4', 'avi', 'mov', 'mkv'],
    );
    final XFile? file = await openFile(
      acceptedTypeGroups: <XTypeGroup>[typeGroup],
    );

    if (file == null) return;

    setState(() {
      _videoPath = file.path;
      _status = "影片準備就緒";
      // Clear previous results
      _analysisResults.clear();
      _currentKeypoints = null;
      _currentFeedback = "";
      _analysisProgress = 0.0;
      _isAnalyzing = false;
    });

    await _initializeVideo(File(file.path));
  }

  Future<void> _initializeVideo(File file) async {
    if (_videoController != null) {
      await _videoController!.dispose();
    }

    _videoController = VideoPlayerController.file(file);
    await _videoController!.initialize();

    _videoController!.addListener(_onVideoTick);

    setState(() {});
  }

  void _onVideoTick() {
    if (_isAnalyzing) return;

    if (_videoController == null || !_videoController!.value.isInitialized)
      return;

    final int currentMs = _videoController!.value.position.inMilliseconds;

    if (_analysisResults.isNotEmpty) {
      int? closestTime;
      int minDiff = 100000;

      for (var time in _analysisResults.keys) {
        final diff = (time - currentMs).abs();
        if (diff < minDiff) {
          minDiff = diff;
          closestTime = time;
        }
      }

      if (closestTime != null && minDiff < 200) {
        final result = _analysisResults[closestTime];
        if (result != null) {
          setState(() {
            _currentKeypoints = (result['keypoints'] as List).map((k) {
              return (k as List).map((e) => (e as num).toDouble()).toList();
            }).toList();

            final analysis = result['analysis'];
            final label = result['label'] ?? "";
            final score = result['score'] ?? 0.0;

            if (analysis != null) {
              // Show label and score
              String scoreText = (score * 100).toStringAsFixed(0);

              // Translate label
              String displayLabelText = label;
              const labelMap = {
                'squat': '深蹲',
                'deadlift': '硬舉',
                'bench_press': '臥推',
                'push_up': '伏地挺身',
                'pull_up': '引體向上',
                'shoulder_press': '肩推',
                'lateral_raise': '側平舉',
                'curl': '二頭彎舉',
                'tricep_extension': '三頭下壓',
                'tricep_pushdown': '三頭下壓', // Handle potential alias
                'crunch': '捲腹',
              };

              String displayLabel;
              if (_selectedAction != '選擇動作') {
                displayLabelText = _selectedAction;
                displayLabel = "動作: $displayLabelText";
              } else {
                if (labelMap.containsKey(label)) {
                  displayLabelText = labelMap[label]!;
                }
                displayLabel = "動作: $displayLabelText ($scoreText%)";
              }
              String feedback = analysis['feedback'] ?? "";

              if (analysis['angles'] != null) {
                _currentAngles = Map<String, double>.from(analysis['angles']);
              } else {
                _currentAngles = {};
              }
              _currentLabel = label;

              _currentFeedback = "$displayLabel\n$feedback";
              _currentFeedbackColor = analysis['color'] ?? Colors.white;
            }
          });
          return;
        }
      }
    }

    if (_currentKeypoints != null) {
      setState(() {
        _currentKeypoints = null;
        _currentFeedback = "";
        _currentLabel = "";
        _currentAngles = {};
      });
    }
  }

  Future<void> _startAnalysis() async {
    if (_videoPath == null || _videoController == null) return;

    setState(() {
      _isAnalyzing = true;
      _status = "正在逐幀分析中，請稍候...";
      _analysisResults.clear();
      _analysisProgress = 0.0;
    });

    // Pause video for analysis
    await _videoController!.pause();

    try {
      final int durationMs = _videoController!.value.duration.inMilliseconds;
      const int stepMs = 200;

      Completer<Map<String, dynamic>>? nextResult;

      // Subscribe to results
      final sub = _poseService.resultStream.listen((data) {
        if (nextResult != null && !nextResult!.isCompleted) {
          nextResult!.complete(data);
        }
      });

      for (int t = 0; t <= durationMs; t += 300) {
        if (!mounted) break;

        setState(() {
          _analysisProgress = t / durationMs;
          _status = "分析進度: ${(_analysisProgress * 100).toStringAsFixed(0)}%";
        });

        // 1. Seek to time
        await _videoController!.seekTo(Duration(milliseconds: t));

        // 2. Wait for frame to render
        await Future.delayed(const Duration(milliseconds: 50));

        // 3. Capture frame
        if (_videoKey.currentContext == null) continue;

        RenderRepaintBoundary? boundary =
            _videoKey.currentContext!.findRenderObject()
                as RenderRepaintBoundary?;

        if (boundary != null) {
          ui.Image image = await boundary.toImage(pixelRatio: 1.0);

          // Optimize: Use rawRgba to avoid PNG encoding overhead (extremely slow)
          ByteData? byteData = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );

          if (byteData != null) {
            final rawBytes = byteData.buffer.asUint8List();

            // 4. Prepare waiter
            nextResult = Completer();

            // 5. Process using raw bytes
            await _poseService.processFrameFromRawBgra(
              rawBytes,
              image.width,
              image.height,
            );

            // 6. Wait for result
            try {
              final result = await nextResult!.future.timeout(
                const Duration(seconds: 2),
              );
              _analysisResults[t] = result;
            } catch (e) {
              print("Timeout analyzing frame at $t ms");
            }
          }
        }
      }

      await sub.cancel();

      // Reset video to start
      if (_videoController != null) {
        await _videoController!.seekTo(Duration.zero);
      }

      setState(() {
        _status = "分析完成！點擊播放查看結果";
        _isAnalyzing = false;
        _analysisProgress = 1.0;

        // Generate Report
        _generateReport();
      });

      // Show Report Dialog
      if (mounted) {
        _showReportDialog();
      }

      // Trigger update to show last frame
      if (mounted) {
        _onVideoTick();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _status = "錯誤: $e";
          _isAnalyzing = false;
        });
      }
      print(e);
    }
  }

  void _onActionChanged(String? newValue) {
    if (newValue == null) return;
    setState(() {
      _selectedAction = newValue;
    });

    if (newValue == '選擇動作') {
      _poseService.setAutoClassification(true);
    } else {
      _poseService.setAutoClassification(false);
      _poseService.setExercise(newValue);
    }
  }

  // Diagnostic Report Data
  List<Map<String, dynamic>> _diagnosticReport = [];

  void _generateReport() {
    _diagnosticReport.clear();
    if (_analysisResults.isEmpty) return;

    // Get config for current action
    Map<String, List<double>> config = _angleConfigs[_selectedAction] ?? {};
    if (config.isEmpty) return; // Try to infer from first result label?

    // 1. Calculate Statistics (Min/Max for each angle)
    Map<String, double> minValues = {};
    Map<String, double> maxValues = {};
    Map<String, int> minTimes = {};
    Map<String, int> maxTimes = {};

    _analysisResults.forEach((time, data) {
      if (data['analysis'] != null && data['analysis']['angles'] != null) {
        final angles = data['analysis']['angles'] as Map<String, dynamic>;
        angles.forEach((key, val) {
          double v = (val as num).toDouble();

          if (!minValues.containsKey(key) || v < minValues[key]!) {
            minValues[key] = v;
            minTimes[key] = time;
          }

          if (!maxValues.containsKey(key) || v > maxValues[key]!) {
            maxValues[key] = v;
            maxTimes[key] = time;
          }
        });
      }
    });

    // 2. Generate Insights based on Config
    const Map<String, String> angleLabels = {
      'knee': '膝蓋',
      'hip': '髖部',
      'elbow': '手肘',
      'back': '背部',
      'shoulder': '肩膀',
      'neck': '頸部',
      'body': '身體',
    };

    config.forEach((key, range) {
      if (range.length < 4) return;
      final greenMin = range[2];
      final greenMax = range[3];
      final label = angleLabels[key] ?? key;

      // Check Max Extension/Flexion key points
      // Logic depends on exercise.
      // For Squat: Min Knee Angle = Max Depth. We care about Min.
      // For Pull Up: Max Elbow Angle = Bottom. Min Elbow = Top.

      // Heuristic: Report both Extremes if they violate or hit targets

      if (minValues.containsKey(key)) {
        double val = minValues[key]!;
        int time = minTimes[key]!;
        String status = "正常";
        Color color = Colors.white;

        if (val < range[0]) {
          status = "角度過小 (危險)";
          color = Colors.redAccent;
        } else if (val >= greenMin && val <= greenMax) {
          status = "完美 (達標)";
          color = Colors.greenAccent;
        } else if (val < greenMin) {
          status = "不足 (未達標)";
          color = Colors.orangeAccent;
        }

        // Only add significant insights
        _diagnosticReport.add({
          'title': '最小${label}角度',
          'value': '${val.toStringAsFixed(0)}°',
          'target': '${greenMin.toInt()}-${greenMax.toInt()}°',
          'status': status,
          'color': color,
          'time': time,
          'suggestion': _getSuggestion(key, val, 'min'),
        });
      }

      if (maxValues.containsKey(key)) {
        double val = maxValues[key]!;
        int time = maxTimes[key]!;
        String status = "正常";
        Color color = Colors.white;

        if (val > range[1]) {
          status = "角度過大 (危險)";
          color = Colors.redAccent;
        } else if (val >= greenMin && val <= greenMax) {
          status = "完美 (達標)";
          color = Colors.greenAccent;
        } else if (val > greenMax) {
          status = "過度 (超過)";
          color = Colors.orangeAccent;
        }

        // Add max point
        _diagnosticReport.add({
          'title': '最大${label}角度',
          'value': '${val.toStringAsFixed(0)}°',
          'target': '${greenMin.toInt()}-${greenMax.toInt()}°',
          'status': status,
          'color': color,
          'time': time,
          'suggestion': _getSuggestion(key, val, 'max'),
        });
      }
    });

    // Sort by time
    _diagnosticReport.sort(
      (a, b) => (a['time'] as int).compareTo(b['time'] as int),
    );
  }

  String _getSuggestion(String key, double val, String type) {
    // Simple heuristic suggestions
    if (_selectedAction.contains('深蹲') || _selectedAction.contains('squat')) {
      if (key == 'knee' && type == 'min') {
        if (val > 100) return '下蹲深度不足，試著蹲低一點';
        if (val < 60) return '下蹲過深，注意膝蓋壓力';
        return '下蹲深度極佳！';
      }
      if (key == 'hip' && type == 'min') {
        if (val > 110) return '髖部活動度不足';
        return '髖部摺疊良好';
      }
    }
    // Add more specific logic here...
    return '保持對標準動作的控制';
  }

  void _showReportDialog() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.6,
        minChildSize: 0.4,
        maxChildSize: 0.9,
        builder: (_, scrollController) => Container(
          decoration: BoxDecoration(
            color: Colors.grey[900],
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            boxShadow: [
              BoxShadow(
                color: Colors.cyanAccent.withOpacity(0.1),
                blurRadius: 20,
                offset: const Offset(0, -5),
              ),
            ],
          ),
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 20),
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Text(
                "$_selectedAction 分析報告",
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 5),
              const Text(
                "點擊項目可跳轉至動作發生瞬間",
                style: TextStyle(color: Colors.cyanAccent, fontSize: 12),
              ),
              const SizedBox(height: 20),
              Expanded(
                child: ListView.separated(
                  controller: scrollController,
                  itemCount: _diagnosticReport.length,
                  separatorBuilder: (_, __) =>
                      Divider(color: Colors.white.withOpacity(0.1)),
                  itemBuilder: (ctx, index) {
                    final item = _diagnosticReport[index];
                    final timeStr = _formatDuration(
                      Duration(milliseconds: item['time']),
                    );

                    return InkWell(
                      onTap: () async {
                        Navigator.pop(ctx);
                        if (_videoController != null) {
                          await _videoController!.seekTo(
                            Duration(milliseconds: item['time']),
                          );
                          await _videoController!.play();
                          Future.delayed(
                            const Duration(seconds: 2),
                            () => _videoController!.pause(),
                          );
                        }
                      },
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.05),
                          borderRadius: BorderRadius.circular(12),
                          border: Border(
                            left: BorderSide(
                              color: item['color'],
                              width: 4,
                            ), // Status Indicator
                          ),
                        ),
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  item['title'],
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white10,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.access_time,
                                        size: 12,
                                        color: Colors.cyanAccent,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        timeStr,
                                        style: const TextStyle(
                                          color: Colors.cyanAccent,
                                          fontFamily: 'monospace',
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Text(
                                  "${item['value']}",
                                  style: TextStyle(
                                    color: item['color'],
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  "/ 目標 ${item['target']}",
                                  style: const TextStyle(
                                    color: Colors.white38,
                                    fontSize: 12,
                                  ),
                                ),
                                const Spacer(),
                                const Icon(
                                  Icons.touch_app,
                                  color: Colors.white24,
                                  size: 16,
                                ),
                                const Text(
                                  " 跳轉",
                                  style: TextStyle(
                                    color: Colors.white24,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                            if (item['suggestion'].toString().isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Text(
                                "${item['suggestion']}",
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(ctx),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white10,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                  child: const Text(
                    "關閉",
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black, // Main background
      appBar: AppBar(
        title: const Text('影片動作分析', style: TextStyle(color: Colors.white)),
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
        elevation: 0,
      ),
      body: Row(
        children: [
          // 1. Left Section: Video Display (Flex 7)
          Expanded(
            flex: 7,
            child: Container(
              margin: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.grey[900],
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.5),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Video Content
                    Center(
                      child:
                          (_videoController != null &&
                              _videoController!.value.isInitialized)
                          ? AspectRatio(
                              aspectRatio: _videoController!.value.aspectRatio,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  RepaintBoundary(
                                    key: _videoKey,
                                    child: VideoPlayer(_videoController!),
                                  ),
                                  // Pose Overlay
                                  if (_currentKeypoints != null)
                                    CustomPaint(
                                      painter: PosePainter(
                                        _currentKeypoints!,
                                        _videoController!.value.size,
                                        isMirrored: false,
                                      ),
                                    ),
                                  // Feedback Overlay (Floating on bottom video)
                                  if (_currentFeedback.isNotEmpty)
                                    Positioned(
                                      bottom: 40,
                                      left: 20,
                                      right: 20,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 16,
                                          vertical: 12,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.black.withOpacity(0.7),
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                          border: Border.all(
                                            color: _currentFeedbackColor
                                                .withOpacity(0.5),
                                          ),
                                        ),
                                        child: Text(
                                          _currentFeedback,
                                          style: TextStyle(
                                            color: _currentFeedbackColor,
                                            fontSize: 18,
                                            fontWeight: FontWeight.bold,
                                          ),
                                          textAlign: TextAlign.center,
                                        ),
                                      ),
                                    ),
                                  // Analysis Overlay
                                  if (_isAnalyzing)
                                    Container(
                                      color: Colors.black87,
                                      child: Center(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const CircularProgressIndicator(
                                              color: Colors.cyanAccent,
                                            ),
                                            const SizedBox(height: 20),
                                            Text(
                                              "分析中...",
                                              style: TextStyle(
                                                color: Colors.cyanAccent,
                                                fontSize: 20,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                            const SizedBox(height: 10),
                                            Text(
                                              _status,
                                              style: const TextStyle(
                                                color: Colors.white70,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            )
                          : Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.video_library_outlined,
                                  size: 80,
                                  color: Colors.grey[700],
                                ),
                                const SizedBox(height: 20),
                                const Text(
                                  "請從右側選單載入影片",
                                  style: TextStyle(
                                    color: Colors.white54,
                                    fontSize: 18,
                                  ),
                                ),
                              ],
                            ),
                    ),

                    // Video Controls (Overlay at bottom)
                    if (_videoController != null &&
                        _videoController!.value.isInitialized &&
                        !_isAnalyzing)
                      Positioned(
                        bottom: 0,
                        left: 0,
                        right: 0,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            vertical: 8,
                            horizontal: 16,
                          ),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Colors.transparent,
                                Colors.black.withOpacity(0.8),
                              ],
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                            ),
                          ),
                          child: Row(
                            children: [
                              IconButton(
                                icon: Icon(
                                  _videoController!.value.isPlaying
                                      ? Icons.pause_circle_filled
                                      : Icons.play_circle_filled,
                                  color: Colors.cyanAccent,
                                  size: 40,
                                ),
                                onPressed: () {
                                  setState(() {
                                    if (_videoController!.value.isPlaying) {
                                      _videoController!.pause();
                                    } else {
                                      if (_videoController!.value.position >=
                                          _videoController!.value.duration) {
                                        _videoController!.seekTo(Duration.zero);
                                      }
                                      _videoController!.play();
                                    }
                                  });
                                },
                              ),
                              Expanded(
                                child: VideoProgressIndicator(
                                  _videoController!,
                                  allowScrubbing: true,
                                  colors: const VideoProgressColors(
                                    playedColor: Colors.cyanAccent,
                                    bufferedColor: Colors.white24,
                                    backgroundColor: Colors.white10,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                "${_formatDuration(_videoController!.value.position)} / ${_formatDuration(_videoController!.value.duration)}",
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(width: 10),
                              // Volume Control
                              Icon(
                                _volume > 0
                                    ? Icons.volume_up
                                    : Icons.volume_off,
                                color: Colors.white70,
                                size: 20,
                              ),
                              SizedBox(
                                width: 100,
                                child: SliderTheme(
                                  data: SliderTheme.of(context).copyWith(
                                    thumbShape: const RoundSliderThumbShape(
                                      enabledThumbRadius: 6,
                                    ),
                                    overlayShape: const RoundSliderOverlayShape(
                                      overlayRadius: 12,
                                    ),
                                    trackHeight: 2,
                                  ),
                                  child: Slider(
                                    value: _volume,
                                    activeColor: Colors.white,
                                    inactiveColor: Colors.white24,
                                    onChanged: (v) {
                                      setState(() {
                                        _volume = v;
                                        _videoController!.setVolume(_volume);
                                      });
                                    },
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),

          // 2. Right Section: Dashboard Panel (Flex 3)
          Expanded(
            flex: 3,
            child: Container(
              color: Colors.grey[900], // Distinct background
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    "分析控制台",
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    _status,
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 20),

                  // Setup Card
                  _buildControlCard(),

                  const SizedBox(height: 20),
                  const Divider(color: Colors.white24),
                  const SizedBox(height: 10),

                  // Angle Monitor Header
                  const Text(
                    "關節角度監測",
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Gauge List
                  Expanded(child: _buildAngleMonitor()),
                ],
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: _diagnosticReport.isNotEmpty
          ? FloatingActionButton.extended(
              onPressed: _showReportDialog,
              backgroundColor: Colors.cyanAccent,
              foregroundColor: Colors.black,
              icon: const Icon(Icons.analytics_outlined),
              label: const Text("查看分析報告"),
            )
          : null,
    );
  }

  String _formatDuration(Duration d) {
    String twoDigits(int n) => n.toString().padLeft(2, "0");
    String twoDigitMinutes = twoDigits(d.inMinutes.remainder(60));
    String twoDigitSeconds = twoDigits(d.inSeconds.remainder(60));
    return "$twoDigitMinutes:$twoDigitSeconds";
  }

  Widget _buildControlCard() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.05),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white10),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Step 1: Select Action
          Row(
            children: [
              const Icon(Icons.directions_run, color: Colors.cyanAccent),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _selectedAction,
                    dropdownColor: Colors.grey[850],
                    isExpanded: true,
                    style: const TextStyle(color: Colors.white, fontSize: 16),
                    icon: const Icon(
                      Icons.arrow_drop_down,
                      color: Colors.white54,
                    ),
                    items: _actions.map((String value) {
                      return DropdownMenuItem<String>(
                        value: value,
                        child: Text(value),
                      );
                    }).toList(),
                    onChanged: _isAnalyzing ? null : _onActionChanged,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Step 2: Select Video
          ElevatedButton.icon(
            onPressed: _isAnalyzing ? null : _pickVideo,
            icon: const Icon(Icons.video_file_outlined),
            label: Text(_videoPath == null ? "選擇影片檔案" : "更換影片"),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.white10,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 16),
              alignment: Alignment.centerLeft,
            ),
          ),

          const SizedBox(height: 16),

          // Step 3: Analyze
          ElevatedButton(
            onPressed: (_videoController != null && !_isAnalyzing)
                ? _startAnalysis
                : null,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.cyanAccent,
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              elevation: 4,
            ),
            child: const Text(
              "開始 AI 分析",
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAngleMonitor() {
    // Determine configs based on _selectedAction or detected label
    Map<String, List<double>> config =
        _angleConfigs[_selectedAction] ?? _angleConfigs[_currentLabel] ?? {};

    if (config.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.show_chart, color: Colors.white24, size: 48),
            SizedBox(height: 10),
            Text("暫無數據", style: TextStyle(color: Colors.white24)),
          ],
        ),
      );
    }

    const Map<String, String> angleLabels = {
      'knee': '膝蓋角度',
      'hip': '髖部角度',
      'elbow': '手肘角度',
      'back': '背部角度',
      'shoulder': '肩膀角度',
      'neck': '頸部角度',
      'body': '身體角度',
    };

    return ListView(
      physics: const BouncingScrollPhysics(),
      children: config.keys.map((key) {
        final value = _currentAngles[key] ?? 0.0;
        final range = config[key] ?? [0, 180, 0, 0];
        final label = angleLabels[key] ?? key;

        return _buildModernGauge(label, value, range);
      }).toList(),
    );
  }

  Widget _buildModernGauge(String label, double value, List<double> range) {
    if (range.length < 4) range = [0, 180, 0, 0];
    final double min = range[0];
    final double max = range[1];
    final double greenMin = range[2];
    final double greenMax = range[3];

    double percent = (value - min) / (max - min);
    percent = percent.clamp(0.0, 1.0);

    bool isGood = value >= greenMin && value <= greenMax;
    Color valueColor = isGood ? Colors.cyanAccent : Colors.orangeAccent;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.05),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(label, style: const TextStyle(color: Colors.white70)),
              Text(
                "${value.toStringAsFixed(0)}°",
                style: TextStyle(
                  color: valueColor,
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              height: 8,
              child: Stack(
                children: [
                  // Track
                  Container(color: Colors.white10),
                  // Green Zone
                  if (greenMax > greenMin)
                    Positioned(
                      left:
                          ((greenMin - min) / (max - min)) *
                          250, // Approximation, layout builder is better but for flex sidebar this works nicely or use FractionallySizedBox
                      width: ((greenMax - greenMin) / (max - min)) * 250,
                      top: 0,
                      bottom: 0,
                      child: Container(color: Colors.green.withOpacity(0.3)),
                    ),
                  // Fill
                  FractionallySizedBox(
                    widthFactor: percent,
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [valueColor.withOpacity(0.5), valueColor],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          if (greenMax > greenMin)
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                "建議: ${greenMin.toInt()}-${greenMax.toInt()}°",
                style: TextStyle(color: Colors.green[300], fontSize: 10),
              ),
            ),
        ],
      ),
    );
  }
}
