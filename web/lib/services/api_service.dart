import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

class ApiService {
  static final ApiService instance = ApiService._internal();

  ApiService._internal();

  static const String baseUrl = 'http://127.0.0.1:5000';

  String? _currentUserUsername;

  void setCurrentUser(String username) {
    _currentUserUsername = username;
  }

  String? get currentUser => _currentUserUsername;

  // --- Auth ---

  Future<bool> login(String username, String password) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'username': username, 'password': password}),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true) {
          _currentUserUsername = username;
          return true;
        }
      }
      return false;
    } catch (e) {
      print('Login error: $e');
      return false;
    }
  }

  Future<Map<String, dynamic>> register(
    String username,
    String password,
    String email,
  ) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/register'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'username': username,
          'password': password,
          'email': email,
        }),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        // Auto login on success? Or just return success
        if (data['success'] == true) {
          _currentUserUsername = username;
        }
        return data;
      } else {
        return jsonDecode(response.body);
      }
    } catch (e) {
      return {'success': false, 'message': e.toString()};
    }
  }

  // --- Profile ---

  Future<Map<String, dynamic>?> getUserProfile(String targetUsername) async {
    if (_currentUserUsername == null) return null;
    try {
      final response = await http.get(
        Uri.parse(
          '$baseUrl/get_user_profile?username=$targetUsername&current_user=$_currentUserUsername',
        ),
      );
      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }
    } catch (e) {
      print('Get profile error: $e');
    }
    return null;
  }

  Future<bool> updateProfile(
    String username, {
    String? displayName,
    String? avatarUrl,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/update_profile'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'username': username,
          'display_name': displayName,
          'avatar_url': avatarUrl,
        }),
      );
      return response.statusCode == 200;
    } catch (e) {
      print('Update profile error: $e');
      return false;
    }
  }

  Future<bool> updateUserStats(
    String username, {
    double? height,
    double? weight,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/update_user_stats'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'username': username,
          'height': height,
          'weight': weight,
        }),
      );
      return response.statusCode == 200;
    } catch (e) {
      print('Update stats error: $e');
      return false;
    }
  }

  // --- Social (Posts) ---

  Future<List<dynamic>> getPosts({String? targetUsername, String? date}) async {
    if (_currentUserUsername == null) return [];

    String url = '$baseUrl/get_posts?current_user=$_currentUserUsername';
    if (targetUsername != null) url += '&username=$targetUsername';
    if (date != null) url += '&date=$date';

    try {
      final response = await http.get(Uri.parse(url));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['posts'] ?? [];
      }
    } catch (e) {
      print('Get posts error: $e');
    }
    return [];
  }

  Future<bool> addPost(
    String username,
    String caption,
    String date, {
    String? imageUrl,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/add_post'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'username': username,
          'caption': caption,
          'date': date,
          'image_url': imageUrl ?? '',
        }),
      );
      return response.statusCode == 200;
    } catch (e) {
      print('Add post error: $e');
      return false;
    }
  }

  Future<Map<String, dynamic>> likePost(int postId, String username) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/like_post'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'post_id': postId, 'username': username}),
      );
      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }
    } catch (e) {
      print('Like post error: $e');
    }
    return {'like_count': 0, 'is_liked': false};
  }

  Future<bool> addComment(int postId, String username, String content) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/add_comment'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'post_id': postId,
          'username': username,
          'content': content,
        }),
      );
      return response.statusCode == 200;
    } catch (e) {
      print('Add comment error: $e');
      return false;
    }
  }

  Future<List<dynamic>> getComments(int postId) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/get_comments?post_id=$postId'),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['comments'] ?? [];
      }
    } catch (e) {
      print('Get comments error: $e');
    }
    return [];
  }

  // --- Training & Stats ---

  Future<Map<String, int>> getStatsByPart(String username) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/stats_by_part?username=$username'),
      );
      if (response.statusCode == 200) {
        final Map<String, dynamic> data = jsonDecode(response.body);
        // Convert dynamic values to int
        return data.map((key, value) => MapEntry(key, value as int));
      }
    } catch (e) {
      print('Get stats by part error: $e');
    }
    return {};
  }

  // For "Daily Duration" usage
  Future<Map<String, dynamic>?> getUserStats(
    String username, {
    String? startDate,
    String? endDate,
  }) async {
    String url = '$baseUrl/get_user_stats?username=$username';
    if (startDate != null) url += '&start_date=$startDate';
    if (endDate != null) url += '&end_date=$endDate';

    try {
      final response = await http.get(Uri.parse(url));
      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }
    } catch (e) {
      print("Get user stats error: $e");
    }
    return null;
  }

  Future<Map<String, dynamic>> getPostLikeStatus(
    String postId,
    String username,
  ) async {
    try {
      final response = await http.get(
        Uri.parse(
          '$baseUrl/get_post_like_status?post_id=$postId&username=$username',
        ),
      );
      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }
    } catch (e) {
      print('Get like status error: $e');
    }
    return {'like_count': 0, 'is_liked': false};
  }

  Future<List<Map<String, dynamic>>> searchUsers(String keyword) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/search_users?keyword=$keyword'),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        // Ensure result is List<Map<String, dynamic>>
        return List<Map<String, dynamic>>.from(data['users'] ?? []);
      }
    } catch (e) {
      print('Search users error: $e');
    }
    return [];
  }

  // --- Notifications ---

  Future<int> getUnreadNotificationCount(String username) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/get_unread_notification_count?username=$username'),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['count'] ?? 0;
      }
    } catch (e) {
      print('Get unread count error: $e');
    }
    return 0;
  }

  Future<List<Map<String, dynamic>>> getNotifications(String username) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/get_notifications?username=$username'),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return List<Map<String, dynamic>>.from(data['notifications'] ?? []);
      }
    } catch (e) {
      print('Get notifications error: $e');
    }
    return [];
  }

  Future<void> markNotificationRead(String id) async {
    await _post('read_notification', {'id': id});
  }

  Future<void> deleteReadNotifications(String username) async {
    await _post('delete_read_notifications', {'username': username});
  }

  // --- Training Schedule & Checks ---

  Future<bool> checkTodayTraining(String username) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/check_today_training?username=$username'),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['has_training'] ?? false;
      }
    } catch (e) {
      print('Check today training error: $e');
    }
    return false;
  }

  Future<Map<String, dynamic>> getTrainingTemplate(String username) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/get_training_template?username=$username'),
      );
      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }
    } catch (e) {
      print('Get training template error: $e');
    }
    return {'schedule': []};
  }

  Future<bool> saveTrainingTemplate(
    String username,
    Map<String, dynamic> template,
  ) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/save_training_template'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'username': username, 'template': template}),
      );
      return response.statusCode == 200;
    } catch (e) {
      print('Save training template error: $e');
      return false;
    }
  }

  Future<bool> shareSchedule(String fromUser, String toUser) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/share_schedule'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'from_user': fromUser, 'to_user': toUser}),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['success'] == true;
      }
      return false;
    } catch (e) {
      print('Share schedule error: $e');
      return false;
    }
  }

  Future<bool> copyScheduleDay(
    String sourceUser,
    String targetUser,
    int sourceDayIdx,
    int targetDayIdx,
  ) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/copy_schedule_day'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'username': sourceUser, // source
          'current_user': targetUser, // target
          'source_day_idx': sourceDayIdx,
          'target_day_idx': targetDayIdx,
        }),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['success'] == true;
      }
      return false;
    } catch (e) {
      print('Copy schedule day error: $e');
      return false;
    }
  }

  Future<List<String>> getDailyCompletion(String username, String date) async {
    try {
      final response = await http.get(
        Uri.parse(
          '$baseUrl/get_daily_completion?username=$username&date=$date',
        ),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return List<String>.from(data['completed_ids'] ?? []);
      }
    } catch (e) {
      print('Get daily completion error: $e');
    }
    return [];
  }

  // --- Training Schedule & Checks ---

  // ... (Existing schedule methods)

  Future<bool> setDailyCompletion(
    String username,
    String date,
    String itemId,
    bool isCompleted,
  ) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/set_daily_completion'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'username': username,
          'date': date,
          'item_id': itemId,
          'is_completed': isCompleted,
        }),
      );
      return response.statusCode == 200;
    } catch (e) {
      print('Set daily completion error: $e');
      return false;
    }
  }

  // --- Workout Logs (Training Records) ---

  Future<List<dynamic>> getWorkoutLogs(String username) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/get_workout_logs?username=$username'),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['logs'] ?? [];
      }
    } catch (e) {
      print('Get workout logs error: $e');
    }
    return [];
  }

  Future<bool> addWorkoutLog(Map<String, dynamic> logData) async {
    try {
      // Transform keys to match api.py expectations
      // Handle both camelCase (from Model) and snake_case (from direct Map)
      final requestData = {
        'username': logData['username'] ?? logData['account'],
        'exercise_name': logData['exercise_name'] ?? logData['exerciseName'],
        'total_sets': logData['total_sets'] ?? logData['totalSets'],
        'duration': logData['duration'],
        'sets_detail': (logData['sets_detail'] is String)
            ? logData['sets_detail']
            : jsonEncode(logData['sets_detail'] ?? logData['setsDetail'] ?? []),
        'body_part': logData['body_part'] ?? logData['bodyPart'],
        'completed_at': logData['completed_at'] ?? logData['completedAt'],
      };

      final response = await http.post(
        Uri.parse('$baseUrl/add_workout_log'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(requestData),
      );
      return response.statusCode == 200;
    } catch (e) {
      print('Add workout log error: $e');
      return false;
    }
  }

  Future<bool> deleteWorkoutLog(String id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/delete_workout_log'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'id': id}),
      );
      return response.statusCode == 200;
    } catch (e) {
      print('Delete workout log error: $e');
      return false;
    }
  }

  Future<bool> deleteWorkoutLogsByDate(String username, String date) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/delete_workout_logs_by_date'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'username': username, 'date': date}),
      );
      return response.statusCode == 200;
    } catch (e) {
      print('Delete workout logs by date error: $e');
      return false;
    }
  }

  // --- Friend System ---

  Future<int> getFriendCount(String username) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/get_friend_count?username=$username'),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['count'] ?? 0;
      }
    } catch (e) {
      print('Get friend count error: $e');
    }
    return 0;
  }

  Future<Map<String, dynamic>> getRelationshipStatus(
    String currentUser,
    String targetUser,
  ) async {
    try {
      final response = await http.get(
        Uri.parse(
          '$baseUrl/get_user_relationship?current_user=$currentUser&target_user=$targetUser',
        ),
      );
      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }
    } catch (e) {
      print('Get relationship error: $e');
    }
    return {'status': 'error'};
  }

  Future<List<String>> getFriends(String username) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/get_friends?username=$username'),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return List<String>.from(data['friends'] ?? []);
      }
    } catch (e) {
      print('Get friends error: $e');
    }
    return [];
  }

  Future<void> sendFriendRequest(String fromUser, String toUser) async {
    await _post('send_friend_request', {
      'from_user': fromUser,
      'to_user': toUser,
    });
  }

  Future<void> dealFriendRequest(String requestId, int status) async {
    final action = status == 1 ? 'accept' : 'reject';
    await _post('deal_friend_request', {'id': requestId, 'action': action});
  }

  Future<List<dynamic>> getFriendRequests(String username) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/get_friend_requests?username=$username'),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['requests'] ?? [];
      }
    } catch (e) {
      print('Get friend requests error: $e');
    }
    return [];
  }

  Future<void> deleteFriend(String user1, String user2) async {
    await _post('delete_friend', {'user1': user1, 'user2': user2});
  }

  // --- Post Management ---

  Future<void> deletePost(String postId) async {
    await _post('delete_post', {'post_id': postId});
  }

  // --- Helpers ---

  Future<dynamic> _post(String endpoint, Map<String, dynamic> body) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/$endpoint'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      );
      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }
    } catch (e) {
      print('Post error for $endpoint: $e');
    }
    return null;
  }

  // --- Images ---

  Future<String?> uploadImage(Uint8List fileData, String filename) async {
    try {
      var request = http.MultipartRequest(
        'POST',
        Uri.parse('$baseUrl/upload_image'),
      );
      request.files.add(
        http.MultipartFile.fromBytes(
          'file',
          fileData,
          filename: filename,
          contentType: MediaType('image', 'jpeg'), // Simple assumption
        ),
      );

      var response = await request.send();
      if (response.statusCode == 200) {
        final respStr = await response.stream.bytesToString();
        final data = jsonDecode(respStr);
        if (data['success'] == true) {
          // The API returns a relative URL like /image/123.
          // We should prepend the baseUrl to make it usable in Flutter Image.network
          return '$baseUrl${data['url']}';
        }
      }
    } catch (e) {
      print('Upload image error: $e');
    }
    return null;
  }

  // Helper to fix URLs if they are relative
  String fixImageUrl(String url) {
    if (url.startsWith('http')) return url;
    if (url.startsWith('/')) return '$baseUrl$url';
    return url;
  }

  // --- Exercise Data ---

  Future<Map<String, List<String>>> getAllExercises() async {
    try {
      final response = await http.get(Uri.parse('$baseUrl/get_all_exercises'));
      if (response.statusCode == 200) {
        final Map<String, dynamic> data = jsonDecode(response.body);
        final Map<String, List<String>> result = {};
        data.forEach((key, value) {
          result[key] = List<String>.from(value ?? []);
        });
        return result;
      }
    } catch (e) {
      print('Get all exercises error: $e');
    }
    return {};
  }
}
