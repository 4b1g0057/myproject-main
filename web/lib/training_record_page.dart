import 'package:flutter/material.dart';
import 'services/api_service.dart';
import 'package:table_calendar/table_calendar.dart';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'training_selection_dialog.dart'; // 確保引入選擇對話框
import 'utils/muscle_colors.dart';

// 保持部位查找邏輯不變
String? getMuscleOfRecord(String record) {
  try {
    final recJson = json.decode(record);
    final part = recJson['part'] ?? '';
    if (part != null && part.isNotEmpty) return part;

    final exercise = recJson['exercise'] ?? '';
    return getMuscleFromExerciseName(exercise);
  } catch (_) {
    return getMuscleFromExerciseName(record);
  }
}

class TrainingRecordPage extends StatefulWidget {
  final String username;
  const TrainingRecordPage({super.key, required this.username});

  @override
  State<TrainingRecordPage> createState() => _TrainingRecordPageState();
}

class _TrainingRecordPageState extends State<TrainingRecordPage> {
  DateTime _focusedDay = DateTime.now();
  DateTime? _selectedDay;
  Map<DateTime, List<Map<String, dynamic>>> _records = {};

  @override
  void initState() {
    super.initState();
    _selectedDay = DateTime.now();
    _focusedDay = DateTime.now();
    _fetchMonthRecords(_focusedDay);
  }

  DateTime clearTime(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

  // 一次抓一整月
  Future<void> _fetchMonthRecords(DateTime month) async {
    try {
      final allLogs = await ApiService.instance.getWorkoutLogs(widget.username);

      Map<DateTime, List<Map<String, dynamic>>> monthMap = {};

      for (final logData in allLogs) {
        // logData is Map
        final log = Map<String, dynamic>.from(logData);
        final completedAtStr = log['completed_at'];
        if (completedAtStr == null) continue;

        final d = DateTime.tryParse(completedAtStr);
        if (d == null) continue;

        // 篩選月份
        if (d.year == month.year && d.month == month.month) {
          final key = clearTime(d);
          monthMap.putIfAbsent(key, () => []);

          List details = [];
          if (log['sets_detail'] is String) {
            try {
              details = jsonDecode(log['sets_detail']);
            } catch (_) {}
          } else if (log['sets_detail'] is List) {
            details = log['sets_detail'];
          }

          final recordMap = {
            'exercise': log['exercise_name'],
            'total_sets': log['total_sets'],
            'total_duration': log['duration'],
            'sets_detail': details,
            'part': log['body_part'] ?? '', // Enum name
          };

          monthMap[key]!.add({'id': log['id'].toString(), 'record': recordMap});
        }
      }

      setState(() {
        _records = monthMap;
      });
    } catch (e) {
      // print("Error fetching records: $e");
    }
  }

  // 輔助函式：新增紀錄
  Future<void> _addRecord(DateTime day, Map<String, dynamic> recordMap) async {
    String? part;
    final exercise = recordMap['exercise'] ?? '';
    // 嘗試自動判斷部位
    part = getMuscleOfRecord(
      jsonEncode({'exercise': exercise, 'part': recordMap['part']}),
    );

    // 如果還是找不到，嘗試從名稱匹配
    if (part == null) {
      for (final p in partColors.keys) {
        if (exercise.toString().contains(p)) {
          part = p;
          break;
        }
      }
    }

    if (part != null) recordMap['part'] = part;

    // 建立 Log Map
    final logData = {
      'username': widget.username,
      'exercise_name': exercise,
      'total_sets': recordMap['total_sets'] ?? 0,
      'duration': recordMap['total_duration'] ?? 0,
      'completed_at': day.toIso8601String(),
      'body_part': part ?? 'others', // English default
      'sets_detail': jsonEncode(recordMap['sets_detail'] ?? []),
    };

    try {
      await ApiService.instance.addWorkoutLog(logData);
      await _fetchMonthRecords(_focusedDay);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('已新增: $exercise')));
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('新增失敗: $e')));
    }
  }

  // 輔助函式：刪除單筆紀錄
  Future<void> _deleteRecord(DateTime day, String id) async {
    try {
      await ApiService.instance.deleteWorkoutLog(id);
      await _fetchMonthRecords(_focusedDay);
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('刪除失敗: $e')));
    }
  }

  // 輔助函式：刪除當日所有紀錄
  Future<void> _deleteAllRecords(DateTime day) async {
    try {
      final dateStr =
          "${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}";
      await ApiService.instance.deleteWorkoutLogsByDate(
        widget.username,
        dateStr,
      );
      await _fetchMonthRecords(_focusedDay);
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('刪除失敗: $e')));
    }
  }

  // 輔助函式：將秒數轉換為可讀格式
  String _formatDuration(dynamic seconds) {
    if (seconds == null) return 'N/A';
    final int sec = seconds is int
        ? seconds
        : int.tryParse(seconds.toString()) ?? 0;
    if (sec >= 3600) return '${(sec / 3600).toStringAsFixed(1)} hr';
    if (sec >= 60) return '${(sec / 60).toStringAsFixed(0)} min';
    return '$sec sec';
  }

  String _getSetsSummary(Map recordMap) {
    final List setDetails = recordMap['sets_detail'] ?? [];
    final int totalSets = recordMap['total_sets'] ?? 0;
    final int durationSecs = recordMap['total_duration'] ?? 0;
    String durationString = _formatDuration(durationSecs);

    if (setDetails.isEmpty) {
      return '$totalSets 組 | $durationString';
    }

    double maxWeight = 0.0;
    int maxReps = 0;
    int completedSets = 0;

    for (var s in setDetails) {
      final weight = (s['weight'] as num?)?.toDouble() ?? 0.0;
      final reps = (s['reps'] as num?)?.toInt() ?? 0;
      if (weight > 0 || reps > 0) completedSets++;
      if (weight > maxWeight) maxWeight = weight;
      if (reps > maxReps) maxReps = reps;
    }

    return '$completedSets/$totalSets 組 | ${maxWeight.toStringAsFixed(1)} kg x $maxReps 次 | $durationString';
  }

  List<Map<String, dynamic>> _getEventsForDay(DateTime day) {
    return _records[clearTime(day)] ?? [];
  }

  // 新增：顯示時間/組數/次數/重量 輸入對話框
  Future<Map<String, dynamic>?> _showDetailsInput(
    String exerciseName,
    int defaultSets,
  ) async {
    String sets = defaultSets.toString();
    String reps = '10'; // 預設 10 下
    String weight = '0';
    String duration = (defaultSets * 60).toString(); // 預設每組 1 分鐘
    final formKey = GlobalKey<FormState>();

    return showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.grey[900],
        title: Text(
          "輸入詳細資訊: $exerciseName",
          style: const TextStyle(color: Colors.white),
        ),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      initialValue: sets,
                      keyboardType: TextInputType.number,
                      onChanged: (v) => sets = v,
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        labelText: '組數',
                        labelStyle: TextStyle(color: Colors.grey),
                        enabledBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: Colors.grey),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: Colors.cyanAccent),
                        ),
                      ),
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      validator: (v) =>
                          (v == null || int.tryParse(v) == null) ? '數字' : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      initialValue: reps,
                      keyboardType: TextInputType.number,
                      onChanged: (v) => reps = v,
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        labelText: '次數/組',
                        labelStyle: TextStyle(color: Colors.grey),
                        enabledBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: Colors.grey),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: Colors.cyanAccent),
                        ),
                      ),
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      validator: (v) =>
                          (v == null || int.tryParse(v) == null) ? '數字' : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextFormField(
                initialValue: weight,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (v) => weight = v,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: '重量 (kg)',
                  labelStyle: TextStyle(color: Colors.grey),
                  enabledBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: Colors.grey),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: Colors.cyanAccent),
                  ),
                ),
                validator: (v) =>
                    (v != null && v.isNotEmpty && double.tryParse(v) == null)
                    ? '必須是數字'
                    : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                initialValue: duration,
                keyboardType: TextInputType.number,
                onChanged: (v) => duration = v,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: '總時長(秒)',
                  labelStyle: TextStyle(color: Colors.grey),
                  enabledBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: Colors.grey),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: Colors.cyanAccent),
                  ),
                ),
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                validator: (v) =>
                    (v == null || int.tryParse(v) == null) ? '必須是數字' : null,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: const Text("取消", style: TextStyle(color: Colors.white70)),
          ),
          ElevatedButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(ctx, {
                  'sets': int.tryParse(sets) ?? defaultSets,
                  'reps': int.tryParse(reps) ?? 0,
                  'weight': double.tryParse(weight) ?? 0.0,
                  'duration': int.tryParse(duration) ?? 0,
                });
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.cyanAccent,
              foregroundColor: Colors.black,
            ),
            child: const Text("確認"),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selectedDay = clearTime(_selectedDay ?? DateTime.now());
    final dayRecords = _records[selectedDay] ?? [];

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text("訓練紀錄", style: TextStyle(color: Colors.white)),
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
        elevation: 0,
      ),
      body: Column(
        children: [
          // 1. 日曆
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 8.0),
            decoration: BoxDecoration(
              color: Colors.grey[900],
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.5),
                  blurRadius: 4,
                ),
              ],
            ),
            child: TableCalendar(
              locale: 'zh_CN',
              firstDay: DateTime.utc(2020, 1, 1),
              lastDay: DateTime.utc(2100, 12, 31),
              focusedDay: _focusedDay,
              selectedDayPredicate: (day) => clearTime(day) == selectedDay,
              onDaySelected: (selectedDayTmp, focusedDay) {
                setState(() {
                  _selectedDay = clearTime(selectedDayTmp);
                  _focusedDay = focusedDay;
                });
              },
              onPageChanged: (focusedDay) {
                _fetchMonthRecords(focusedDay);
                setState(() => _focusedDay = focusedDay);
              },
              eventLoader: _getEventsForDay,
              headerStyle: const HeaderStyle(
                formatButtonVisible: false,
                titleCentered: true,
                titleTextStyle: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
                leftChevronIcon: Icon(Icons.chevron_left, color: Colors.white),
                rightChevronIcon: Icon(
                  Icons.chevron_right,
                  color: Colors.white,
                ),
              ),
              daysOfWeekStyle: const DaysOfWeekStyle(
                weekdayStyle: TextStyle(color: Colors.grey),
                weekendStyle: TextStyle(color: Colors.redAccent),
              ),
              calendarStyle: CalendarStyle(
                defaultTextStyle: const TextStyle(color: Colors.white),
                weekendTextStyle: const TextStyle(color: Colors.white70),
                outsideTextStyle: const TextStyle(color: Colors.grey),
                selectedDecoration: const BoxDecoration(
                  color: Colors.cyanAccent,
                  shape: BoxShape.circle,
                ),
                selectedTextStyle: const TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.bold,
                ),
                todayDecoration: BoxDecoration(
                  color: Colors.redAccent.withValues(alpha: 0.5),
                  shape: BoxShape.circle,
                ),
                markerDecoration: BoxDecoration(
                  color: Colors.cyanAccent.withValues(alpha: 0.8),
                  shape: BoxShape.circle,
                ),
              ),
              calendarBuilders: CalendarBuilders(
                markerBuilder: (context, date, events) {
                  final List<Map<String, dynamic>> eventList = events
                      .whereType<Map<String, dynamic>>()
                      .toList();
                  final muscleSet = <String>{};
                  for (final e in eventList) {
                    final recordMap = e['record'];
                    final recordString = recordMap['exercise'] as String? ?? '';
                    final p = recordMap['part'] as String?;
                    final m = p ?? getMuscleOfRecord(recordString);
                    if (m != null) muscleSet.add(m);
                  }
                  if (muscleSet.isEmpty) return null;
                  return Positioned(
                    bottom: 4,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: muscleSet
                          .take(4)
                          .map(
                            (m) => Container(
                              margin: const EdgeInsets.symmetric(horizontal: 1),
                              width: 5,
                              height: 5,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: partColors[m] ?? Colors.white24,
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  );
                },
              ),
            ),
          ),

          // 2. 標題與操作
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  "${selectedDay.year}-${selectedDay.month}-${selectedDay.day} 的訓練紀錄 (${dayRecords.length})",
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    fontSize: 18,
                  ),
                ),
                if (dayRecords.isNotEmpty)
                  TextButton.icon(
                    onPressed: () async {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          backgroundColor: Colors.grey[900],
                          title: const Text(
                            "全部刪除？",
                            style: TextStyle(color: Colors.white),
                          ),
                          content: const Text(
                            "確定要刪除當日所有訓練紀錄嗎？",
                            style: TextStyle(color: Colors.white70),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text(
                                "取消",
                                style: TextStyle(color: Colors.white70),
                              ),
                            ),
                            ElevatedButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.redAccent,
                                foregroundColor: Colors.black,
                              ),
                              child: const Text("全部刪除"),
                            ),
                          ],
                        ),
                      );
                      if (confirmed == true) {
                        await _deleteAllRecords(selectedDay);
                      }
                    },
                    icon: const Icon(
                      Icons.delete_forever,
                      color: Colors.redAccent,
                    ),
                    label: const Text(
                      "全部刪除",
                      style: TextStyle(color: Colors.redAccent),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // 3. 列表
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              itemCount: dayRecords.length,
              itemBuilder: (context, index) {
                final rec = dayRecords[index];
                final recordMap = rec['record'] as Map? ?? {};
                final id = rec['id'];
                final String name = recordMap['exercise'] ?? '未知動作';
                final String setsSummary = _getSetsSummary(recordMap);
                final String? p = recordMap['part'];
                final String part = (p != null && p.isNotEmpty)
                    ? p
                    : (getMuscleOfRecord(name) ?? '未知');
                final Color partColor = partColors[part] ?? Colors.white24;

                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.grey[900],
                    borderRadius: BorderRadius.circular(10),
                    border: Border(
                      left: BorderSide(color: partColor, width: 4),
                    ),
                  ),
                  child: ListTile(
                    contentPadding: const EdgeInsets.only(left: 12, right: 8),
                    title: Text(
                      name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    subtitle: Text(
                      setsSummary,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                    ),
                    leading: Icon(Icons.circle, color: partColor, size: 10),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete, color: Colors.redAccent),
                      onPressed: () async {
                        final confirmed = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            backgroundColor: Colors.grey[900],
                            title: const Text(
                              "刪除這項訓練？",
                              style: TextStyle(color: Colors.white),
                            ),
                            content: Text(
                              name,
                              style: const TextStyle(color: Colors.white),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(ctx, false),
                                child: const Text(
                                  "取消",
                                  style: TextStyle(color: Colors.white70),
                                ),
                              ),
                              ElevatedButton(
                                onPressed: () => Navigator.pop(ctx, true),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.redAccent,
                                  foregroundColor: Colors.black,
                                ),
                                child: const Text("刪除"),
                              ),
                            ],
                          ),
                        );
                        if (confirmed == true && id != null) {
                          await _deleteRecord(selectedDay, id);
                        }
                      },
                    ),
                  ),
                );
              },
            ),
          ),

          // 4. 改進的：加入訓練紀錄按鈕
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: ElevatedButton(
              onPressed: () async {
                // 這裡使用 TrainingSelectionDialog 來選擇動作
                // 1. 等待選擇結果回傳
                final selectionResult = await showDialog<Map<String, dynamic>>(
                  context: context,
                  builder: (ctx) => TrainingSelectionDialog(
                    currentDay: "紀錄", // 僅顯示用
                    onAddPlan: (exerciseName, setsStr) {
                      // 這裡留空或僅做 log，因為我們改用 await result
                    },
                  ),
                );

                // 2. 如果有選擇動作，則繼續詢問詳細資訊
                if (selectionResult != null) {
                  final exerciseName = selectionResult['name'] as String;
                  final setsStr = selectionResult['sets'] as String;

                  final details = await _showDetailsInput(
                    exerciseName,
                    int.tryParse(setsStr) ?? 3,
                  );

                  if (details != null) {
                    final int sets = details['sets'];
                    final int reps = details['reps'] ?? 0;
                    final double weight = details['weight'] ?? 0.0;
                    final int duration = details['duration'] ?? 0;

                    // 構建 sets_detail 列表 (假設每組都一樣)
                    List<Map<String, dynamic>> setDetails = [];
                    for (int i = 0; i < sets; i++) {
                      setDetails.add({'reps': reps, 'weight': weight});
                    }

                    // 3. 新增紀錄
                    final recMap = {
                      'exercise': exerciseName,
                      'total_sets': sets,
                      'total_duration': duration, // 總時長
                      'sets_detail': setDetails,
                      // part 會在 _addRecord 自動判斷
                    };
                    _addRecord(selectedDay, recMap);
                  }
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.cyanAccent,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(
                  horizontal: 30,
                  vertical: 15,
                ),
              ),
              child: const Text(
                "加入訓練紀錄",
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// 保持部位查找邏輯不變
