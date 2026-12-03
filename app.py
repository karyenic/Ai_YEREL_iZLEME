import threading
import time
import webbrowser

from flask import Flask, render_template, jsonify, request
from routes.system import bp as system_bp

from config import (FLASK_HOST, FLASK_PORT, FLASK_DEBUG,
                    DEFAULT_MODEL, CHAT_MODEL)
from core import database, ollama_client

from routes.candidates import bp as candidates_bp
from routes.excel import bp as excel_bp
from routes.chat import bp as chat_bp
from routes.metrics import bp as metrics_bp
from routes.keep import bp as keep_bp
from routes.word import bp as word_bp

app = Flask(__name__, template_folder="templates", static_folder="static")

app.register_blueprint(system_bp)
app.register_blueprint(candidates_bp)
app.register_blueprint(excel_bp)
app.register_blueprint(chat_bp)
app.register_blueprint(metrics_bp)
app.register_blueprint(keep_bp)
app.register_blueprint(word_bp)

@app.route("/")
def index():
    return render_template("index.html")


@app.route("/chat")
def chat_page():
    return render_template("chat.html")


@app.route("/metrics")
def metrics_page():
    return render_template("metrics.html")


@app.route("/api/ollama/durum")
def ollama_durum():
    return jsonify(ollama_client.durum_ozeti())


@app.route("/api/ollama/warmup", methods=["POST"])
def ollama_warmup():
    from config import PRIMARY_MODELS
    d = request.get_json() or {}
    istenen = (d.get("model") or "").strip()
    m = istenen if istenen in PRIMARY_MODELS else CHAT_MODEL
    ok = ollama_client.warm_up(m)
    return jsonify({"ok": ok, "model": m})

@app.route("/api/models")
def api_models():
    """UI icin model listesi (tek kaynak: config.PRIMARY_MODELS)."""
    from config import PRIMARY_MODELS
    return jsonify({
        "models": list(PRIMARY_MODELS),
        "default": DEFAULT_MODEL
    })

def _arka_plan():
    print("Ollama warm-up basliyor...")
    ollama_client.warm_up(CHAT_MODEL)
    
    # v20: Excel import ve watcher devre disi birakildi.
    print("Excel ve Keep import devre disi. Arka plan isleri tamamlandi.")


def _tarayici_ac():
    time.sleep(2)
    try:
        webbrowser.open(f"http://{FLASK_HOST}:{FLASK_PORT}")
        print(f"Tarayici acildi: http://{FLASK_HOST}:{FLASK_PORT}")
    except Exception as e:
        print(f"Tarayici acilamadi: {e}")


if __name__ == "__main__":
    print("Veritabanlari hazirlaniyor...")
    database.init_all()

    threading.Thread(target=_arka_plan, daemon=True).start()
    threading.Thread(target=_tarayici_ac, daemon=True).start()

    print(f"\nFlask basliyor: http://{FLASK_HOST}:{FLASK_PORT}\n")
    app.run(host=FLASK_HOST, port=FLASK_PORT, debug=FLASK_DEBUG, threaded=True)