import 'package:flutter/material.dart';

// 使用您提供的顏色映射 (只包含主要部位)
const Map<String, Color> partColors = {
  "胸": Colors.red,
  "背": Colors.blue,
  "腿": Colors.green,
  "肩": Colors.orange,
  "手臂": Colors.purple,
  "核心": Colors.teal,
  "其他": Colors.grey, // 確保有一個默認顏色
};

// 💡 關鍵輔助函式：將動作名映射到主要部位名
String getMuscleFromExerciseName(String actionName) {
  String lowerName = actionName.toLowerCase();

  // 優先檢查英文 Enum names
  if (lowerName == 'chest') return '胸';
  if (lowerName == 'back') return '背';
  if (lowerName == 'legs') return '腿';
  if (lowerName == 'shoulders') return '肩';
  if (lowerName == 'arms') return '手臂';
  if (lowerName == 'core') return '核心';
  if (lowerName == 'cardio') return '有氧'; // 若有

  // 優先檢查完整的部位名稱
  if (actionName.contains("胸部")) return "胸";
  if (actionName.contains("背部")) return "背";
  if (actionName.contains("腿部")) return "腿";
  if (actionName.contains("肩部")) return "肩";
  if (actionName.contains("手臂")) return "手臂";
  if (actionName.contains("核心")) return "核心";
  if (actionName.contains("腹部")) return "核心"; // 腹部也歸類到核心
  if (actionName.contains("臀部")) return "腿"; // 臀部歸類到腿
  if (actionName.contains("三頭")) return "手臂"; // 三頭歸類到手臂

  // 接著檢查單字開頭 (例如: "胸-臥推" -> "胸")
  for (final mainPart in partColors.keys) {
    if (actionName.startsWith(mainPart) && mainPart != '其他') {
      return mainPart;
    }
  }
  // 預設將無法匹配的項目歸類為 '其他'
  return '其他';
}
