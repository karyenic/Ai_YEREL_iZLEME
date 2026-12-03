from flask import Blueprint, jsonify, send_file
import io
from datetime import datetime
from core.excel_io import excel_disa_aktar
from config import IZLENEN_EXCEL

bp = Blueprint("excel", __name__, url_prefix="/api/excel")


# ═══════════════════════════════════════════════════════════
# Son import sonucunu sakla (açılış bildirimi için)
# ═══════════════════════════════════════════════════════════
_son_import = {
    "zaman": None,
    "eklenen": 0,
    "atlanan": 0,
    "mesaj": "Henüz tarama yapılmadı"
}


def durum_guncelle(eklenen, atlanan, mesaj):
    """_arka_plan() tarafından çağrılır."""
    global _son_import
    _son_import = {
        "zaman": datetime.now().strftime("%H:%M:%S"),
        "eklenen": eklenen,
        "atlanan": atlanan,
        "mesaj": mesaj
    }


@bp.route("/durum", methods=["GET"])
def durum():
    """Frontend açılışta bu endpoint'i çağırır."""
    return jsonify(_son_import)


@bp.route("/import", methods=["POST"])
def import_route():
    """v20: Excel import devre disi birakildi."""
    return jsonify({"ok": False, "msg": "Excel ice aktarma devre disi birakildi."}), 403


@bp.route("/export", methods=["GET"])
def export():
    data = excel_disa_aktar()
    if data is None:
        return jsonify({"error": "Veri yok"}), 404
    return send_file(
        io.BytesIO(data),
        mimetype="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        as_attachment=True,
        download_name="linkedin_adaylar.xlsx"
    )
