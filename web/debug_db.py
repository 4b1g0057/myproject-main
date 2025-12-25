
import sqlite3
import os

DB_PATH = 'db.sqlite3'

if not os.path.exists(DB_PATH):
    print(f"Database not found at {DB_PATH}")
else:
    conn = sqlite3.connect(DB_PATH)
    c = conn.cursor()
    
    print("--- Table Info: workout_logs ---")
    try:
        c.execute("PRAGMA table_info(workout_logs)")
        for col in c.fetchall():
            print(col)
    except Exception as e:
        print(e)
        
    print("\n--- Last 10 Workout Logs ---")
    try:
        c.execute("SELECT id, username, exercise_name, duration, completed_at FROM workout_logs ORDER BY id DESC LIMIT 10")
        rows = c.fetchall()
        print(f"{'ID':<5} {'Username':<10} {'Duration':<10} {'Date':<25} {'Exercise'}")
        print("-" * 60)
        for row in rows:
            id_val, user, ex, dur, date = row
            print(f"{id_val:<5} {user:<10} {dur:<10} {date:<25} {ex}")
    except Exception as e:
        print(e)

    conn.close()
