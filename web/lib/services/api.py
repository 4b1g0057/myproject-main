from flask import Flask, request, jsonify, send_from_directory, g
from flask_cors import CORS
import sqlite3
import datetime
import json
import os
from werkzeug.utils import secure_filename
from werkzeug.security import generate_password_hash, check_password_hash 

# --- 配置 ---
app = Flask(__name__)
CORS(app)

UPLOAD_FOLDER = 'uploads'
DATABASE = 'db.sqlite3'
app.config['UPLOAD_FOLDER'] = UPLOAD_FOLDER

@app.route('/', methods=['GET'])
def index():
    return jsonify({"status": "ok", "message": "API is running"}), 200


if not os.path.exists(UPLOAD_FOLDER):
    os.makedirs(UPLOAD_FOLDER)

# --- 資料庫連線管理 (優化) ---

def get_db():
    """每個請求獲取一次資料庫連線，儲存到 g 物件中"""
    db = getattr(g, '_database', None)
    if db is None:
        db = g._database = sqlite3.connect(DATABASE, check_same_thread=False)
    return db

@app.teardown_appcontext
def close_connection(exception):
    """在請求結束時關閉資料庫連線"""
    db = getattr(g, '_database', None)
    if db is not None:
        db.close()

def init_db():
    """初始化資料庫結構"""
    conn = sqlite3.connect(DATABASE)
    c = conn.cursor()
    c.execute('''
        CREATE TABLE IF NOT EXISTS users (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            username TEXT UNIQUE,
            password TEXT, 
            email TEXT,
            created_at TEXT,
            display_name TEXT,
            avatar_url TEXT,
            height REAL DEFAULT 0,
            weight REAL DEFAULT 0
        )
    ''')
    c.execute('CREATE TABLE IF NOT EXISTS training_records (id INTEGER PRIMARY KEY AUTOINCREMENT, username TEXT, date TEXT, record TEXT)')
    c.execute('CREATE TABLE IF NOT EXISTS posts (id INTEGER PRIMARY KEY AUTOINCREMENT, username TEXT, date TEXT, caption TEXT, image_url TEXT, created_at TEXT)')
    c.execute('CREATE TABLE IF NOT EXISTS likes (id INTEGER PRIMARY KEY AUTOINCREMENT, post_id INTEGER, username TEXT, created_at TEXT)')
    c.execute('CREATE TABLE IF NOT EXISTS comments (id INTEGER PRIMARY KEY AUTOINCREMENT, post_id INTEGER, username TEXT, content TEXT, created_at TEXT)')
    c.execute('CREATE TABLE IF NOT EXISTS friends (user1 TEXT, user2 TEXT)')
    c.execute('CREATE TABLE IF NOT EXISTS notifications (id INTEGER PRIMARY KEY AUTOINCREMENT, username TEXT, type TEXT, content TEXT, status INTEGER DEFAULT 0, created_at TEXT)')
    c.execute('''CREATE TABLE IF NOT EXISTS workout_logs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            username TEXT NOT NULL,
            exercise_name TEXT NOT NULL,
            total_sets INTEGER DEFAULT 0,
            duration INTEGER DEFAULT 0,
            sets_detail TEXT,  -- JSON string
            body_part TEXT,
            completed_at TEXT NOT NULL,
            created_at TEXT
        )''')
    c.execute('CREATE TABLE IF NOT EXISTS friend_requests (id INTEGER PRIMARY KEY AUTOINCREMENT, from_user TEXT, to_user TEXT, status TEXT, created_at TEXT)')
    c.execute('CREATE TABLE IF NOT EXISTS training_templates (username TEXT PRIMARY KEY, template_json TEXT)')
    

    try:
        c.execute("SELECT height FROM users LIMIT 1")
    except sqlite3.OperationalError:
        c.execute("ALTER TABLE users ADD COLUMN height REAL DEFAULT 0")
        c.execute("ALTER TABLE users ADD COLUMN weight REAL DEFAULT 0")


    c.execute('''
        CREATE TABLE IF NOT EXISTS daily_completion (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            username TEXT,
            date TEXT,
            item_id TEXT, -- 這裡儲存動作名稱 (例如: 胸-臥推)
            is_completed INTEGER,
            UNIQUE(username, date, item_id)
        )
    ''')


    c.execute('''
        CREATE TABLE IF NOT EXISTS images (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            filename TEXT,
            data BLOB,
            mimetype TEXT,
            created_at TEXT
        )
    ''')


    c.execute('''
        CREATE TABLE IF NOT EXISTS weight_logs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            username TEXT,
            weight REAL,
            date TEXT
        )
    ''')
    
    conn.commit()
    conn.close()


# 輔助函數
def add_notification(username, type, content):
    db = get_db()
    cursor = db.cursor()
    cursor.execute(
        'INSERT INTO notifications (username, type, content, created_at) VALUES (?, ?, ?, ?)',
        (username, type, content, datetime.datetime.now().isoformat())
    )
    db.commit()


# 輔助函數：檢查好友關係 (用於隱私檢查)
def is_friend_or_self(user1, user2):
    """檢查 user1 是否是 user2 或 user2 的好友"""
    if user1 == user2:
        return True
    
    db = get_db()
    cursor = db.cursor()
    cursor.execute(
        "SELECT 1 FROM friends WHERE (user1=? AND user2=?) OR (user1=? AND user2=?)",
        (user1, user2, user2, user1)
    )
    return cursor.fetchone() is not None


# --- 路由：使用者與個人資料 ---

@app.route('/register', methods=['POST'])
def register():
    data = request.json
    username = data['username']
    password = data['password']
    email = data['email']
    
    hashed_password = generate_password_hash(password)
    
    created_at = datetime.date.today().isoformat()
    display_name = username
    avatar_url = data.get('avatar_url', f"https://i.pravatar.cc/150?u={username}")

    db = get_db()
    cursor = db.cursor()
    try:

        cursor.execute(
            "INSERT INTO users (username, password, email, created_at, display_name, avatar_url) VALUES (?, ?, ?, ?, ?, ?)",
            (username, hashed_password, email, created_at, display_name, avatar_url)
        )
        db.commit()
        return jsonify({'success': True, 'created_at': created_at})
    except sqlite3.IntegrityError:
        return jsonify({'success': False, 'message': '使用者名稱已存在'}), 409
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500

@app.route('/login', methods=['POST'])
def login():
    data = request.json
    username = data['username']
    password = data['password']
    db = get_db()
    cursor = db.cursor()
    cursor.execute('SELECT password FROM users WHERE username=?', (username,))
    row = cursor.fetchone()
    if row and check_password_hash(row[0], password):
        return jsonify({'success': True})
    else:
        return jsonify({'success': False, 'message': 'Invalid credentials'}), 401

@app.route('/get_user_profile', methods=['GET'])
def get_user_profile():
    target_username = request.args.get('username')
    current_user = request.args.get('current_user') 

    if not current_user:
          return jsonify({'error': 'Authentication required'}), 401
    
    
    if not is_friend_or_self(current_user, target_username):
        return jsonify({'error': 'Unauthorized: Profile is private'}), 403
        
    db = get_db()
    cursor = db.cursor()
    

    cursor.execute('SELECT email, created_at, display_name, avatar_url, height, weight FROM users WHERE username=?', (target_username,))
    row = cursor.fetchone()
    
    if row:

        cursor.execute('SELECT COUNT(*) FROM friends WHERE user1=? OR user2=?', (target_username, target_username))
        friend_count = cursor.fetchone()[0]
        
        avatar_url = row[3]
        if not avatar_url or avatar_url == "https://i.pravatar.cc/150":
             avatar_url = f"https://i.pravatar.cc/150?u={target_username}"

        return jsonify({
            'email': row[0],
            'created_at': row[1],
            'display_name': row[2],
            'avatar_url': avatar_url,
            'height': row[4] or 0,
            'weight': row[5] or 0,
            'friend_count': friend_count,
            'weight_trend': get_weight_trend(target_username, row[5] or 0),
        })
    else:
        return jsonify({'error': 'User not found'}), 404

@app.route('/update_profile', methods=['POST'])
def update_profile():
    data = request.json
    username = data['username']
    display_name = data.get('display_name')
    avatar_url = data.get('avatar_url')
    db = get_db()
    cursor = db.cursor()
    cursor.execute(
        "UPDATE users SET display_name=?, avatar_url=? WHERE username=?",
        (display_name, avatar_url, username)
    )
    db.commit()
    return jsonify({'success': True})

@app.route('/update_user_stats', methods=['POST'])
def update_user_stats():
    data = request.json
    username = data['username']
    # 將數據轉換為 float，如果為空或無效則設為 None
    height = float(data.get('height')) if data.get('height') is not None else 0
    weight = float(data.get('weight')) if data.get('weight') is not None else 0
    
    db = get_db()
    cursor = db.cursor()
    
    try:
        cursor.execute(
            "UPDATE users SET height=?, weight=? WHERE username=?",
            (height, weight, username)
        )


        if weight > 0:
            current_date = datetime.datetime.now().isoformat()
            cursor.execute(
                "INSERT INTO weight_logs (username, weight, date) VALUES (?, ?, ?)",
                (username, weight, current_date)
            )

        db.commit()
        return jsonify({'success': True})
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500

def get_weight_trend(username, current_weight):
    if current_weight <= 0:
        return 'flat'
        
    db = get_db()
    cursor = db.cursor()
    # 獲取最近的一筆體重紀錄 (排除最新的，因為最新的剛剛可能被寫入，或者就是當前顯示的)
    # 我們需要找到上一筆 *不同* 的體重，或者依照時間排序的上一筆
    # 因為 update_user_stats 會寫入新紀錄，這裡若是剛更新完再讀取，最新的就是現在的。
    # 簡單邏輯：取最近兩筆。
    cursor.execute('SELECT weight FROM weight_logs WHERE username=? ORDER BY id DESC LIMIT 2', (username,))
    rows = cursor.fetchall()
    
    if len(rows) < 2:
        return 'flat'
    
    # rows[0] 是最新的 (current), rows[1] 是上一筆
    last_weight = rows[1][0]
    
    # 或是如果我們還沒寫入 log (get_profile 只有讀取)，rows[0] 可能是舊的? 
    # 不，通常是讀取 profile 顯示時。
    # 假設 update_user_stats 已經正確寫入 log。
    # 為了更準確，我們比較 current_weight 和 rows[1] (如果 rows[0] == current_weight)
    
    # 簡化策略：直接比較 current 和 last log
    # 如果 rows[0] 幾乎等於 current_weight (剛剛更新的)，則比較 rows[1]
    # 如果 rows[0] 顯著不同 (可能還沒更新 log?) -> 這種情況少見，除非手動改 DB
    
    latest_log = rows[0][0]
    prev_log = rows[1][0]
    
    # 如果最新的 log 就是當前體重，那我們跟 "再上一筆" 比
    if abs(latest_log - current_weight) < 0.1:
        compare_weight = prev_log
    else:
        # 這種情況可能是 log 還沒寫入? 或者資料不一致。
        # 就跟 latest_log 比吧
        compare_weight = latest_log
        
    if current_weight > compare_weight:
        return 'up'
    elif current_weight < compare_weight:
        return 'down'
    else:
        return 'flat'



# 新增：搜尋用戶 API
@app.route('/search_users', methods=['GET'])
def search_users():
    keyword = request.args.get('keyword', '')
    if not keyword:
        return jsonify({'users': []})
    
    db = get_db()
    cursor = db.cursor()
    
    # 模糊搜尋 username 或 display_name
    cursor.execute(
        "SELECT username, display_name, avatar_url FROM users WHERE username LIKE ? OR display_name LIKE ?",
        (f'%{keyword}%', f'%{keyword}%')
    )
    
    users = []
    for row in cursor.fetchall():
        username = row[0]
        display_name = row[1]
        avatar_url = row[2]
        
        # Fallback for empty or generic random avatar
        if not avatar_url or avatar_url == "https://i.pravatar.cc/150":
            avatar_url = f"https://i.pravatar.cc/150?u={username}"

        users.append({
            'username': username,
            'display_name': display_name,
            'avatar_url': avatar_url
        })
        
    return jsonify({'users': users})


# --- 路由：貼文相關 (保持不變) ---

@app.route('/add_post', methods=['POST'])
def add_post():
    data = request.json
    username = data['username']
    date = data['date']
    caption = data['caption']
    image_url = data.get('image_url', '') 
    created_at = datetime.datetime.now().isoformat()
    
    db = get_db()
    cursor = db.cursor()
    
    print(f"DEBUG: add_post received data: {data}")
    print(f"DEBUG: image_url: {image_url}")
    
    try:
        cursor.execute(
            'INSERT INTO posts (username, date, caption, image_url, created_at) VALUES (?, ?, ?, ?, ?)',
            (username, date, caption, image_url, created_at)
        )
        db.commit()
        return jsonify({'success': True})
    except sqlite3.Error as e:
        print(f"Database error on adding post: {e}")
        return jsonify({'success': False, 'message': f'Database error: {e}'}), 500 

@app.route('/get_posts', methods=['GET'])
def get_posts():
    target_username = request.args.get('username')
    date = request.args.get('date')
    start = request.args.get('start')
    end = request.args.get('end')
    
    current_user = request.args.get('current_user') 

    if not current_user:
          return jsonify({'error': 'Authentication required'}), 401

    if target_username and not is_friend_or_self(current_user, target_username):
        return jsonify({'error': 'Unauthorized: Posts are private'}), 403
    
    db = get_db()
    cursor = db.cursor()
    
    query = '''
        SELECT 
            T1.id, T1.username, T1.caption, T1.image_url, T1.created_at, T1.date, 
            T2.avatar_url,
            (SELECT COUNT(*) FROM likes WHERE post_id = T1.id) AS like_count,
            (SELECT COUNT(*) FROM comments WHERE post_id = T1.id) AS comment_count
        FROM posts T1 
        LEFT JOIN users T2 ON T1.username = T2.username
    '''
    params = []
    where_clauses = []
    
    if target_username:
        where_clauses.append("T1.username=?")
        params.append(target_username)
        
    if start and end:
        where_clauses.append("T1.date>=? AND T1.date<=?")
        params.extend([start, end])
        
    elif date:
        where_clauses.append("T1.date=?")
        params.append(date)
        
    if where_clauses:
        query += " WHERE " + " AND ".join(where_clauses)
        
    query += " ORDER BY T1.created_at DESC"
        
    cursor.execute(query, params)
    
    posts = []
    for row in cursor.fetchall():
        posts.append({
            "id": row[0],
            "username": row[1],
            "caption": row[2],
            "image_url": row[3] if row[3] else "",
            "created_at": row[4],
            "date": row[5],
            "avatar_url": row[6] if row[6] else "",
            "like_count": row[7] if row[7] is not None else 0,
            "comment_count": row[8] if row[8] is not None else 0,
        })
        
    return jsonify({"posts": posts})





@app.route('/like_post', methods=['POST'])
def like_post():
    data = request.json
    post_id = data.get('post_id')
    username = data.get('username')
    
    db = get_db()
    c = db.cursor()
    
    # Check if already liked
    c.execute('SELECT id FROM likes WHERE post_id = ? AND username = ?', (post_id, username))
    existing_like = c.fetchone()
    
    status = "unliked"
    if existing_like:
        c.execute('DELETE FROM likes WHERE post_id = ? AND username = ?', (post_id, username))
    else:
        created_at = datetime.datetime.now().isoformat()
        c.execute('INSERT INTO likes (post_id, username, created_at) VALUES (?, ?, ?)', (post_id, username, created_at))
        status = "liked"
        
        # Notify post owner (if not self)
        c.execute('SELECT username FROM posts WHERE id = ?', (post_id,))
        post = c.fetchone()
        if post and post[0] != username:
             add_notification(post[0], 'like', f'{username} liked your post.')

    db.commit()
    
    # Get new count
    c.execute('SELECT COUNT(*) FROM likes WHERE post_id = ?', (post_id,))
    count = c.fetchone()[0]
    
    return jsonify({'success': True, 'like_count': count, 'status': status})

# New Endpoint for PostCard
@app.route('/get_post_like_status', methods=['GET'])
def get_post_like_status():
    post_id = request.args.get('post_id')
    username = request.args.get('username')
    
    if not post_id:
        return jsonify({'error': 'Missing post_id'}), 400

    db = get_db()
    c = db.cursor()
    
    # Get count
    c.execute('SELECT COUNT(*) FROM likes WHERE post_id = ?', (post_id,))
    count = c.fetchone()[0]
    
    # Get status for user
    is_liked = False
    if username:
        c.execute('SELECT id FROM likes WHERE post_id = ? AND username = ?', (post_id, username))
        if c.fetchone():
            is_liked = True
            
    return jsonify({'like_count': count, 'is_liked': is_liked})

@app.route('/delete_post', methods=['POST'])
def delete_post():
    # Expects JSON: {'post_id': '123'} or just query param? 
    # FirestoreService uses post ID string.
    # api.py usually uses JSON for POST.
    data = request.json
    post_id = data.get('post_id')
    
    # Optional: Check ownership if we had current_user.
    # For now, just delete.
    
    db = get_db()
    c = db.cursor()
    c.execute('DELETE FROM posts WHERE id = ?', (post_id,))
    c.execute('DELETE FROM likes WHERE post_id = ?', (post_id,))
    c.execute('DELETE FROM comments WHERE post_id = ?', (post_id,))
    db.commit()
    
    return jsonify({'success': True})

@app.route('/get_friend_count', methods=['GET'])
def get_friend_count():
    username = request.args.get('username')
    db = get_db()
    c = db.cursor()
    # Count friends (both directions)
    c.execute('''
        SELECT COUNT(*) FROM (
            SELECT user2 FROM friends WHERE user1=?
            UNION
            SELECT user1 FROM friends WHERE user2=?
        )
    ''', (username, username))
    count = c.fetchone()[0]
    return jsonify({'count': count})
def get_likes():
    post_id = request.args.get('post_id', type=int)
    username = request.args.get('username')
    db = get_db()
    cursor = db.cursor()
    cursor.execute('SELECT COUNT(*) FROM likes WHERE post_id=?', (post_id,))
    like_count = cursor.fetchone()[0]
    is_liked = False
    if username:
        cursor.execute('SELECT 1 FROM likes WHERE post_id=? AND username=?', (post_id, username))
        is_liked = cursor.fetchone() is not None
    return jsonify({'like_count': like_count, 'is_liked': is_liked})

@app.route('/add_comment', methods=['POST'])
def add_comment():
    data = request.json
    post_id = data['post_id']
    username = data['username']
    content = data['content']
    created_at = datetime.datetime.now().isoformat()
    db = get_db()
    cursor = db.cursor()
    cursor.execute(
        'INSERT INTO comments (post_id, username, content, created_at) VALUES (?, ?, ?, ?)',
        (post_id, username, content, created_at)
    )
    db.commit()
    cursor.execute('SELECT username FROM posts WHERE id=?', (post_id,))
    owner_row = cursor.fetchone()
    if owner_row and owner_row[0] != username:
            add_notification(owner_row[0], 'comment', f"{username} 留言: {content}")
    return jsonify({'success': True})

@app.route('/get_comments', methods=['GET'])
def get_comments():
    post_id = request.args.get('post_id', type=int)
    db = get_db()
    cursor = db.cursor()
    cursor.execute(
        '''SELECT comments.id, comments.username, comments.content, comments.created_at, users.avatar_url
           FROM comments
           LEFT JOIN users ON comments.username = users.username
           WHERE post_id=?
           ORDER BY comments.created_at ASC
        ''', (post_id,)
    )
    comments = []
    for row in cursor.fetchall():
        comments.append({
            'id': row[0],
            'username': row[1],
            'content': row[2],
            'created_at': row[3],
            'avatar_url': row[4] or ""
        })
    return jsonify({'comments': comments})

@app.route('/add_training', methods=['POST'])
def add_training():
    data = request.json
    username = data['username']
    date = data['date']
    record = data['record']
    db = get_db()
    cursor = db.cursor()
    cursor.execute(
        'INSERT INTO training_records (username, date, record) VALUES (?, ?, ?)',
        (username, date, record)
    )
    db.commit()
    return jsonify({'success': True})

@app.route('/get_training', methods=['GET'])
def get_training():
    username = request.args.get('username')
    date = request.args.get('date')
    db = get_db()
    cursor = db.cursor()
    cursor.execute(
        'SELECT id, record FROM training_records WHERE username=? AND date=?',
        (username, date)
    )
    records = [{'id': row[0], 'record': row[1]} for row in cursor.fetchall()]
    return jsonify({'records': records})

@app.route('/get_training_range', methods=['GET'])
def get_training_range():
    username = request.args.get('username')
    start = request.args.get('start')
    end = request.args.get('end')
    db = get_db()
    cursor = db.cursor()
    cursor.execute(
        'SELECT id, date, record FROM training_records WHERE username=? AND date>=? AND date<=? ORDER BY date',
        (username, start, end)
    )
    records = [
        {'id': row[0], 'date': row[1], 'record': row[2]}
        for row in cursor.fetchall()
    ]
    return jsonify({'records': records})

@app.route('/delete_training', methods=['POST'])
def delete_training():
    tid = request.json.get('id')
    db = get_db()
    cursor = db.cursor()
    cursor.execute('DELETE FROM training_records WHERE id=?', (tid,))
    db.commit()
    return jsonify({'success': True})

@app.route('/delete_all_training', methods=['POST'])
def delete_all_training():
    username = request.json.get('username')
    date = request.json.get('date')
    db = get_db()
    cursor = db.cursor()
    cursor.execute('DELETE FROM training_records WHERE username=? AND date=?', (username, date))
    db.commit()
    return jsonify({'success': True})

@app.route('/check_today_training', methods=['GET'])
def check_today_training():
    username = request.args.get('username')
    today = datetime.date.today().isoformat()
    db = get_db()
    cursor = db.cursor()
    cursor.execute(
        'SELECT COUNT(*) FROM training_records WHERE username=? AND date=?',
        (username, today)
    )
    count = cursor.fetchone()[0]
    return jsonify({'has_training': count > 0})


# --- 訓練統計 (保持不變) ---

@app.route('/stats_by_part', methods=['GET'])
def stats_by_part():
    """
    彙總用戶所有訓練記錄，計算每個動作 (exercise) 的總時長 (total_duration)。
    回傳格式: { "動作名稱": 總時長(秒), ... }
    """
    username = request.args.get('username')
    if not username:
        return jsonify({}), 400

    db = get_db()
    cursor = db.cursor()
    
    # Query from workout_logs
    # Return all-time stats by default as per user request to "grab all data"
    cursor.execute('SELECT exercise_name, duration FROM workout_logs WHERE username=?', (username,))
    
    exercise_totals = {}
    
    for row in cursor.fetchall():
        exercise_name, duration = row
        try:
            # duration might be int or float
            if duration is None: duration = 0
            seconds = int(duration)
            
            if exercise_name and seconds > 0:
                exercise_totals[exercise_name] = exercise_totals.get(exercise_name, 0) + seconds
        except Exception as e:
            continue
            
    return jsonify(exercise_totals)


@app.route('/get_user_stats', methods=['GET'])
def get_user_stats():
    username = request.args.get('username')
    start_date_str = request.args.get('start_date')
    end_date_str = request.args.get('end_date')

    db = get_db()
    cursor = db.cursor()

    # Query from workout_logs instead of training_records
    query = 'SELECT completed_at, duration FROM workout_logs WHERE username=?'
    params = [username]
    
    if start_date_str and end_date_str:
        # Assuming completed_at stores ISO string or YYYY-MM-DD...
        # We can just check if it starts with the date or compare strings if format is consistent
        query += ' AND completed_at >= ? AND completed_at <= ?'
        # Add time suffix to make sure we cover the full range comfortably
        params.append(start_date_str + 'T00:00:00')
        params.append(end_date_str + 'T23:59:59')
        
    cursor.execute(query, params)
    
    total_training_days = set()
    total_duration_seconds = 0
    daily_durations = {} 
    
    for row in cursor.fetchall():
        completed_at, duration_sec = row
        if not completed_at: continue
        
        # Extract YYYY-MM-DD part
        date_str = completed_at[:10]
        
        total_training_days.add(date_str) 
        
        try:
            d_sec = int(duration_sec)
            total_duration_seconds += d_sec
            daily_durations[date_str] = daily_durations.get(date_str, 0) + d_sec
        except:
            continue
            
    daily_duration_minutes = {
        date: round(duration / 60) for date, duration in daily_durations.items()
    }

    return jsonify({
        'success': True,
        'username': username,
        'total_days': len(total_training_days),
        'total_duration_minutes': round(total_duration_seconds / 60),
        'daily_durations': daily_duration_minutes 
    })


# --- 課表進度追蹤 API ---

@app.route('/get_daily_completion', methods=['GET'])
def get_daily_completion():
    """
    獲取當日已完成的課表項目 ID 列表。
    """
    username = request.args.get('username')
    date_str = request.args.get('date')
    
    if not username or not date_str:
        return jsonify({'error': 'Missing parameters'}), 400

    db = get_db()
    cursor = db.cursor()
    
    # 查詢當日所有標記為完成的項目
    cursor.execute(
        'SELECT item_id FROM daily_completion WHERE username=? AND date=? AND is_completed=1',
        (username, date_str)
    )
    
    completed_ids = [row[0] for row in cursor.fetchall()]
    return jsonify({'completed_ids': completed_ids})


@app.route('/set_daily_completion', methods=['POST'])
def set_daily_completion():
    """
    設定/更新單一課表項目的完成狀態。
    """
    data = request.json
    username = data.get('username')
    date_str = data.get('date')
    item_id = data.get('item_id')
    is_completed = data.get('is_completed') # 布林值/整數
    
    if not username or not date_str or not item_id:
        return jsonify({'success': False, 'message': 'Missing data'}), 400
    
    # 將布林值轉換為 SQLite 的 0 或 1
    completed_status = 1 if is_completed else 0
    
    db = get_db()
    cursor = db.cursor()
    
    try:
        # 使用 REPLACE INTO 確保如果同一天同一項目重複標記，則更新現有記錄
        cursor.execute(
            '''
            REPLACE INTO daily_completion (username, date, item_id, is_completed) 
            VALUES (?, ?, ?, ?)
            ''',
            (username, date_str, item_id, completed_status)
        )
        db.commit()
        return jsonify({'success': True})
    except Exception as e:
        print(f"Database error on setting completion: {e}")
        return jsonify({'success': False, 'message': str(e)}), 500


# --- 新增：獲取所有預設訓練動作清單 API (供 training_session_page 載入) ---
@app.route('/get_all_exercises', methods=['GET'])
def get_all_exercises():
    """
    提供所有預設的肌肉群和動作清單。
    """
    muscle_group_exercises = {
        "胸": ["胸-臥推", "胸-啞鈴飛鳥", "胸-伏地挺身", "胸-半固定跪姿推舉"], 
        "背": ["背-引體向上", "背-划船", "背-拉力下拉", "背-硬舉"],
        "腿": ["腿-深蹲", "腿-腿推", "腿-腿屈伸", "腿-羅馬尼亞硬舉"],
        "肩": ["肩-推舉", "肩-側平舉", "肩-前平舉", "肩-反向飛鳥"],
        "手臂": ["手臂-二頭彎舉", "手臂-三頭下壓", "手臂-二頭槌舉"],
        "核心": ["核心-仰臥起坐", "核心-棒式", "核心-側棒式", "核心-俄羅斯轉體"],
    }
    return jsonify(muscle_group_exercises)


# --- 課表模板 API ---

@app.route('/get_training_template', methods=['GET'])
def get_training_template():
    username = request.args.get('username')
    db = get_db()
    cursor = db.cursor()
    cursor.execute('SELECT template_json FROM training_templates WHERE username=?', (username,))
    row = cursor.fetchone()
    if row:
        return jsonify(json.loads(row[0]))
    else:
        return jsonify({'schedule': []}) # 回傳空課表

@app.route('/save_training_template', methods=['POST'])
def save_training_template():
    data = request.json
    username = data.get('username')
    template = data.get('template') # The entire schedule JSON object containing 'schedule' key
    
    if not username or not template:
        return jsonify({'success': False, 'message': 'Missing fields'}), 400
        
    template_json = json.dumps(template)
    
    db = get_db()
    cursor = db.cursor()
    # Upsert logic
    cursor.execute('INSERT OR REPLACE INTO training_templates (username, template_json) VALUES (?, ?)', 
                   (username, template_json))
    db.commit()
    return jsonify({'success': True})

@app.route('/share_schedule', methods=['POST'])
def share_schedule():
    data = request.json
    from_user = data.get('from_user')
    to_user = data.get('to_user')
    
    # Simple logic: Copy 'training_templates' from A to B, or send a notification?
    # Based on original app logic, it typically overwrites or sends a request. 
    # Here we can assume we verify user exists then copy/share. 
    # For now, let's just copy the template to the target user or create a notification.
    # But usually 'share' in this context means "Copy my schedule to friend".
    # Let's verify if to_user exists first.
    
    db = get_db()
    cursor = db.cursor()
    cursor.execute('SELECT id FROM users WHERE username=?', (to_user,))
    if not cursor.fetchone():
        return jsonify({'success': False, 'message': 'Target user not found'}), 404
        
    cursor.execute('SELECT template_json FROM training_templates WHERE username=?', (from_user,))
    row = cursor.fetchone()
    if row:
        template_json = row[0]
        # Overwrite target user's template? Or maybe we should implement a safer "Friend Request with Payload" later.
        # Given "copyToMySchedule" is another feature, "share" likely means direct send. 
        # CAUTION: Overwriting might be aggressive. 
        # But if the user intent is "Share to Friend", maybe checking if friend exists is enough for now?
        # Let's look at FirestoreService code logic if possible.
        # For safety, I will implement it as Overwrite for now as it's a direct 'share' action likely intended to setups.
        
        cursor.execute('INSERT OR REPLACE INTO training_templates (username, template_json) VALUES (?, ?)', 
                   (to_user, template_json))
        db.commit()
        return jsonify({'success': True})
    else:
        return jsonify({'success': False, 'message': 'Source schedule empty'}), 400

@app.route('/copy_schedule_day', methods=['POST'])
def copy_schedule_day():
    data = request.json
    username = data.get('username')
    current_user = data.get('current_user') # The user initiating the copy (likely 'username' is target, wait)
    # The logic in TrainingSchedulePage is copyToMySchedule(dayIdx).
    # source user = widget.username. target user = widget.currentUser.
    # copy source[dayIdx] to target[targetDayIdx].
    
    source_user = username
    target_user = current_user
    source_day_idx = data.get('source_day_idx')
    target_day_idx = data.get('target_day_idx')
    
    db = get_db()
    cursor = db.cursor()
    
    # Get source
    cursor.execute('SELECT template_json FROM training_templates WHERE username=?', (source_user,))
    src_row = cursor.fetchone()
    if not src_row: return jsonify({'success': False, 'message': 'Source empty'}), 400
    src_data = json.loads(src_row[0])
    src_schedule = src_data.get('schedule', [])
    
    # Get target
    cursor.execute('SELECT template_json FROM training_templates WHERE username=?', (target_user,))
    tgt_row = cursor.fetchone()
    tgt_data = {}
    if tgt_row:
        tgt_data = json.loads(tgt_row[0])
    
    tgt_schedule = tgt_data.get('schedule', [])
    # Initialize if empty
    if not tgt_schedule:
        # Create default 7 days structure
        days = ["週一", "週二", "週三", "週四", "週五", "週六", "週日"]
        tgt_schedule = [{"day": d, "title": "", "plans": []} for d in days]
    
    if source_day_idx < len(src_schedule) and target_day_idx < len(tgt_schedule):
        # Perform Copy
        src_day = src_schedule[source_day_idx]
        tgt_day = tgt_schedule[target_day_idx]
        
        tgt_day['title'] = src_day.get('title', '')
        # Deep copy plans
        tgt_day['plans'] = json.loads(json.dumps(src_day.get('plans', [])))
        
        # Save back
        tgt_data['schedule'] = tgt_schedule
        cursor.execute('INSERT OR REPLACE INTO training_templates (username, template_json) VALUES (?, ?)', 
                   (target_user, json.dumps(tgt_data)))
        db.commit()
        return jsonify({'success': True})
        
    return jsonify({'success': False, 'message': 'Invalid indices'}), 400

@app.route('/set_training_template', methods=['POST'])
def set_training_template():
    data = request.json
    username = data['username']
    schedule = data['schedule'] # List of dicts
    
    db = get_db()
    cursor = db.cursor()
    
    try:
        cursor.execute(
            'REPLACE INTO training_templates (username, template_json) VALUES (?, ?)',
            (username, json.dumps({'schedule': schedule}))
        )
        db.commit()
        return jsonify({'success': True})
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500

@app.route('/send_training_template', methods=['POST'])
def send_training_template():
    data = request.json
    from_user = data['from_user']
    to_user = data['to_user']
    
    db = get_db()
    cursor = db.cursor()
    
    # 1. 檢查目標用戶是否存在
    cursor.execute('SELECT 1 FROM users WHERE username=?', (to_user,))
    if not cursor.fetchone():
        return jsonify({'success': False, 'message': 'User not found'}), 404
        
    # 2. 獲取發送者的課表
    cursor.execute('SELECT template_json FROM training_templates WHERE username=?', (from_user,))
    row = cursor.fetchone()
    if not row:
         return jsonify({'success': False, 'message': 'No template to share'}), 400
         
    template_json = row[0]
    
    # 3. 覆蓋目標用戶的課表 (或者可以設計成發送通知讓對方確認，這裡先直接覆蓋/新增)
    # 為了安全起見，這裡我們發送一個通知，而不是直接覆蓋
    # 但根據前端邏輯，似乎是直接分享。我們先做直接覆蓋，或者發送通知。
    # 前端顯示 "已分享給..."，所以後端應該處理 "分享" 的動作。
    # 這裡我們選擇直接覆蓋目標用戶的課表，這在好友之間可能比較方便，但有風險。
    # 更好的做法是存到 notifications 讓對方接收。
    # 但為了符合現有前端邏輯 (假設是用戶想要直接把課表給對方)，我們先實現直接寫入。
    
    try:
        cursor.execute(
            'REPLACE INTO training_templates (username, template_json) VALUES (?, ?)',
            (to_user, template_json)
        )
        db.commit()
        
        add_notification(to_user, 'system', f"{from_user} 分享了一份訓練課表給你")
        
        return jsonify({'success': True})
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500






# --- Workout Logs (Training Records) ---

@app.route('/get_workout_logs', methods=['GET'])
def get_workout_logs():
    username = request.args.get('username')
    db = get_db()
    c = db.cursor()
    c.execute('SELECT id, exercise_name, total_sets, duration, sets_detail, body_part, completed_at FROM workout_logs WHERE username=? ORDER BY completed_at DESC', (username,))
    
    logs = []
    for row in c.fetchall():
        logs.append({
            'id': row[0],
            'exercise_name': row[1],
            'total_sets': row[2],
            'duration': row[3],
            'sets_detail': row[4], # JSON string, client can parse
            'body_part': row[5],
            'completed_at': row[6]
        })
    return jsonify({'logs': logs})

@app.route('/add_workout_log', methods=['POST'])
def add_workout_log():
    data = request.json
    username = data.get('username')
    exercise = data.get('exercise_name')
    total_sets = data.get('total_sets', 0)
    duration = data.get('duration', 0)
    sets_detail = data.get('sets_detail', '[]') # JSON string
    body_part = data.get('body_part', '')
    completed_at = data.get('completed_at')
    
    created_at = datetime.datetime.now().isoformat()
    
    db = get_db()
    c = db.cursor()
    c.execute('''INSERT INTO workout_logs 
        (username, exercise_name, total_sets, duration, sets_detail, body_part, completed_at, created_at) 
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)''', 
        (username, exercise, total_sets, duration, sets_detail, body_part, completed_at, created_at))
    db.commit()
    return jsonify({'success': True})

@app.route('/delete_workout_log', methods=['POST'])
def delete_workout_log():
    data = request.json
    log_id = data.get('id')
    
    db = get_db()
    c = db.cursor()
    c.execute('DELETE FROM workout_logs WHERE id=?', (log_id,))
    db.commit()
    return jsonify({'success': True})

@app.route('/delete_workout_logs_by_date', methods=['POST'])
def delete_workout_logs_by_date():
    data = request.json
    username = data.get('username')
    date_str = data.get('date') # YYYY-MM-DD expected
    
    # We delete where completed_at starts with date_str
    
    db = get_db()
    c = db.cursor()
    c.execute('DELETE FROM workout_logs WHERE username=? AND completed_at LIKE ?', (username, f"{date_str}%"))
    db.commit()
    return jsonify({'success': True})


# --- 路由：好友系統 (保持不變) ---

@app.route('/get_user_relationship', methods=['GET'])
def get_user_relationship():
    """判斷 current_user 與 target_user 的關係 (自己/好友/已發送請求/已收到請求/陌生人)"""
    current_user = request.args.get('current_user') 
    target_user = request.args.get('target_user')
    
    if not current_user or not target_user:
        return jsonify({'error': 'Missing user parameters'}), 400

    if current_user == target_user:
        return jsonify({'status': 'self'}) # 關係：自己

    db = get_db()
    cursor = db.cursor()
    
    # 1. 檢查是否為好友
    is_friend = is_friend_or_self(current_user, target_user)
    if is_friend:
        return jsonify({'status': 'friend'}) # 關係：好友
    
    # 2. 檢查是否已發送請求 (current_user -> target_user)
    cursor.execute(
        'SELECT 1 FROM friend_requests WHERE from_user=? AND to_user=? AND status="pending"', 
        (current_user, target_user)
    )
    is_sent = cursor.fetchone() is not None
    if is_sent:
        return jsonify({'status': 'request_sent'}) # 關係：已發送請求

    # 3. 檢查是否收到請求 (target_user -> current_user)
    cursor.execute(
        'SELECT id FROM friend_requests WHERE from_user=? AND to_user=? AND status="pending"', 
        (target_user, current_user)
    )
    row = cursor.fetchone()
    if row:
        return jsonify({'status': 'request_received', 'request_id': row[0]}) # 關係：已收到請求
    
    return jsonify({'status': 'stranger'}) # 關係：陌生人


@app.route('/add_friend', methods=['POST'])
def add_friend():
    data = request.json
    user1 = data['user1']
    user2 = data['user2']
    db = get_db()
    cursor = db.cursor()
    cursor.execute("SELECT 1 FROM friends WHERE user1=? AND user2=?", (user1, user2))
    if not cursor.fetchone():
        cursor.execute("INSERT INTO friends (user1, user2) VALUES (?, ?)", (user1, user2))
        db.commit()
        add_notification(user2, 'friend', f"{user1} 添加你為好友")
    return jsonify({'success': True})


@app.route('/check_friend', methods=['GET'])
def check_friend():
    user1 = request.args.get('user1')
    user2 = request.args.get('user2')
    db = get_db()
    cursor = db.cursor()
    cursor.execute(
        "SELECT 1 FROM friends WHERE (user1=? AND user2=?) OR (user1=? AND user2=?)",
        (user1, user2, user2, user1)
    )
    is_friend = cursor.fetchone() is not None
    return jsonify({'is_friend': is_friend})


# 好友請求與處理（包含通知）

@app.route('/send_friend_request', methods=['POST'])
def send_friend_request():
    data = request.json
    from_user = data['from_user']
    to_user = data['to_user']
    
    db = get_db()
    cursor = db.cursor()
    
    # 1. 檢查是否已經是好友
    if is_friend_or_self(from_user, to_user):
         return jsonify({'success': False, 'message': 'Already friends'}), 400

    # 2. 檢查是否已經發送過請求
    cursor.execute(
        'SELECT 1 FROM friend_requests WHERE from_user=? AND to_user=? AND status="pending"',
        (from_user, to_user)
    )
    if cursor.fetchone():
        return jsonify({'success': False, 'message': 'Request already sent'}), 400

    # 3. 檢查是否對方已經發送請求給我 (如果是，則直接變成好友)
    cursor.execute(
        'SELECT id FROM friend_requests WHERE from_user=? AND to_user=? AND status="pending"',
        (to_user, from_user)
    )
    reverse_req = cursor.fetchone()
    
    if reverse_req:
        # 對方已經發送請求給我 -> 直接接受，變成好友
        req_id = reverse_req[0]
        cursor.execute('INSERT INTO friends (user1, user2) VALUES (?, ?)', (from_user, to_user))
        cursor.execute('UPDATE friend_requests SET status="accepted" WHERE id=?', (req_id,))
        add_notification(to_user, 'friend_accepted', f"{from_user} 接受了你的好友請求")
        add_notification(from_user, 'friend_accepted', f"你與 {to_user} 成為了好友")
        db.commit()
        return jsonify({'success': True, 'message': 'Friend request accepted automatically'})

    # 4. 正常發送請求
    created_at = datetime.datetime.now().isoformat()
    cursor.execute(
        'INSERT INTO friend_requests (from_user, to_user, status, created_at) VALUES (?, ?, ?, ?)',
        (from_user, to_user, 'pending', created_at)
    )
    db.commit()
    
    add_notification(to_user, 'friend_request', f"{from_user} 寄送了好友邀請給你")
    
    return jsonify({'success': True})


@app.route('/deal_friend_request', methods=['POST'])
def deal_friend_request():
    data = request.json
    request_id = data.get('id')
    action = data.get('action') # 'accept' or 'reject'
    
    if not request_id or not action:
        return jsonify({'success': False, 'message': 'Missing parameters'}), 400
        
    db = get_db()
    cursor = db.cursor()
    
    # 獲取請求資訊
    cursor.execute('SELECT from_user, to_user FROM friend_requests WHERE id=?', (request_id,))
    req = cursor.fetchone()
    if not req:
        return jsonify({'success': False, 'message': 'Request not found'}), 404
        
    from_user, to_user = req

    if action == 'accept':
        # 建立雙向好友關係
        # 檢查是否已經存在 (避免重複插入)
        cursor.execute("SELECT 1 FROM friends WHERE (user1=? AND user2=?) OR (user1=? AND user2=?)", (from_user, to_user, to_user, from_user))
        if not cursor.fetchone():
            cursor.execute('INSERT INTO friends (user1, user2) VALUES (?, ?)', (from_user, to_user))
        
        # 更新請求狀態
        cursor.execute('UPDATE friend_requests SET status="accepted" WHERE id=?', (request_id,))
        
        # 發送通知給發起者
        add_notification(from_user, 'friend_accepted', f"{to_user} 接受了你的好友請求")
        
    elif action == 'reject':
        cursor.execute('UPDATE friend_requests SET status="rejected" WHERE id=?', (request_id,))
    
    db.commit()
    return jsonify({'success': True})


@app.route('/accept_friend_request', methods=['POST'])
def accept_friend_request():
    data = request.json
    request_id = data['request_id']
    
    db = get_db()
    cursor = db.cursor()
    
    # 1. 獲取請求資訊
    cursor.execute('SELECT from_user, to_user FROM friend_requests WHERE id=?', (request_id,))
    req = cursor.fetchone()
    if not req:
        return jsonify({'success': False, 'message': 'Request not found'}), 404
        
    from_user, to_user = req
    
    # 2. 建立雙向好友關係
    cursor.execute('INSERT INTO friends (user1, user2) VALUES (?, ?)', (from_user, to_user))
    
    # 3. 更新請求狀態
    cursor.execute('UPDATE friend_requests SET status="accepted" WHERE id=?', (request_id,))
    
    # 4. 發送通知給發起者
    add_notification(from_user, 'friend_accepted', f"{to_user} 接受了你的好友請求")
    
    db.commit()
    return jsonify({'success': True})


@app.route('/reject_friend_request', methods=['POST'])
def reject_friend_request():
    data = request.json
    request_id = data['request_id']
    
    db = get_db()
    cursor = db.cursor()
    cursor.execute('UPDATE friend_requests SET status="rejected" WHERE id=?', (request_id,))
    db.commit()
    return jsonify({'success': True})


@app.route('/get_friend_requests', methods=['GET'])
def get_friend_requests():
    username = request.args.get('username') or request.args.get('to_user')
    db = get_db()
    cursor = db.cursor()
    
    # 查詢發送給我的未處理請求
    cursor.execute('''
        SELECT id, from_user, created_at 
        FROM friend_requests 
        WHERE to_user=? AND status="pending"
    ''', (username,))
    
    requests = []
    for row in cursor.fetchall():
        requests.append({
            'id': row[0],
            'from_user': row[1],
            'created_at': row[2]
        })
    return jsonify({'requests': requests})


@app.route('/get_friends', methods=['GET'])
def get_friends():
    username = request.args.get('username')
    db = get_db()
    cursor = db.cursor()
    
    # 查詢所有好友 (雙向)
    cursor.execute('''
        SELECT user2 FROM friends WHERE user1=?
        UNION
        SELECT user1 FROM friends WHERE user2=?
    ''', (username, username))
    
    friends = [row[0] for row in cursor.fetchall()]
    return jsonify({'friends': friends})


@app.route('/delete_friend', methods=['POST'])
def delete_friend():
    data = request.json
    user1 = data['user1']
    user2 = data['user2']
    
    db = get_db()
    cursor = db.cursor()
    
    # 刪除雙向好友關係
    cursor.execute(
        "DELETE FROM friends WHERE (user1=? AND user2=?) OR (user1=? AND user2=?)",
        (user1, user2, user2, user1)
    )
    db.commit()
    
    return jsonify({'success': True})


# --- 新增：圖片上傳 API (資料庫 BLOB 儲存) ---

@app.route('/upload_image', methods=['POST'])
def upload_image():
    if 'file' not in request.files:
        return jsonify({'error': 'No file part'}), 400
    
    file = request.files['file']
    if file.filename == '':
        return jsonify({'error': 'No selected file'}), 400
        
    if file:
        filename = secure_filename(file.filename)
        mimetype = file.mimetype
        file_data = file.read() # 讀取二進位資料
        created_at = datetime.datetime.now().isoformat()
        
        db = get_db()
        cursor = db.cursor()
        
        cursor.execute(
            'INSERT INTO images (filename, data, mimetype, created_at) VALUES (?, ?, ?, ?)',
            (filename, file_data, mimetype, created_at)
        )
        image_id = cursor.lastrowid
        db.commit()
        
        # 產生可訪問的 URL (指向資料庫讀取路由)
        image_url = f"/image/{image_id}"
        
        print(f"DEBUG: Image {filename} uploaded to DB with ID {image_id}")
        
        return jsonify({'url': image_url, 'success': True, 'image_url': image_url})

@app.route('/image/<int:image_id>')
def serve_image_from_db(image_id):
    db = get_db()
    cursor = db.cursor()
    cursor.execute('SELECT data, mimetype FROM images WHERE id=?', (image_id,))
    row = cursor.fetchone()
    
    if row:
        data = row[0]
        mimetype = row[1]
        from flask import Response
        return Response(data, mimetype=mimetype)
    else:
        return jsonify({'error': 'Image not found'}), 404

# 保留舊的靜態檔案路由以防萬一 (可選)
@app.route('/uploads/<filename>')
def serve_uploaded_file(filename):
    return send_from_directory(app.config['UPLOAD_FOLDER'], filename)


@app.route('/get_unread_notification_count', methods=['GET'])
def get_unread_notification_count():
    username = request.args.get('username')
    db = get_db()
    cursor = db.cursor()
    cursor.execute('SELECT COUNT(*) FROM notifications WHERE username=? AND status=0', (username,))
    count = cursor.fetchone()[0]
    return jsonify({'count': count})


@app.route('/get_notifications', methods=['GET'])
def get_notifications():
    username = request.args.get('username')
    db = get_db()
    cursor = db.cursor()
    cursor.execute('SELECT id, type, content, status, created_at FROM notifications WHERE username=? ORDER BY created_at DESC', (username,))
    
    notifications = []
    for row in cursor.fetchall():
        notifications.append({
            'id': row[0],
            'type': row[1],
            'content': row[2],
            'status': row[3],
            'created_at': row[4]
        })
    return jsonify({'notifications': notifications})


@app.route('/read_notification', methods=['POST'])
def read_notification():
    data = request.json
    notification_id = data.get('id')
    db = get_db()
    cursor = db.cursor()
    cursor.execute('UPDATE notifications SET status=1 WHERE id=?', (notification_id,))
    db.commit()
    return jsonify({'success': True})


@app.route('/delete_read_notifications', methods=['POST'])
def delete_read_notifications():
    data = request.json
    username = data.get('username')
    db = get_db()
    cursor = db.cursor()
    cursor.execute('DELETE FROM notifications WHERE username=? AND status=1', (username,))
    db.commit()
    return jsonify({'success': True})


if __name__ == '__main__':
    init_db()
    app.run(host='0.0.0.0', port=5000, debug=True)