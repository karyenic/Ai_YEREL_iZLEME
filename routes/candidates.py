import sqlite3
from flask import Blueprint, jsonify, request
from config import ADAY_DB, OLAY_TIPLERI

from core.ai_intent import analiz_et
from core.database import (
    aday_durum_otomatik_guncelle,
    adaylari_getir,
    aday_ekle,
    aday_sil,
    tum_adaylari_sil,
    aday_karti_getir,
    aday_profil_guncelle,
    aday_gelisme_ekle,
    _statu_adi
)

bp = Blueprint(
    "candidates",
    __name__,
    url_prefix="/api/candidates"
)


@bp.route("", methods=["GET"])
def listele():
    return jsonify(adaylari_getir())


@bp.route("", methods=["POST"])
def ekle():
    d = request.get_json() or {}

    ok = aday_ekle(
        d.get("isim", ""),
        d.get("tarih", ""),
        d.get("aciklama", ""),
        d.get("davet", 0),
        d.get("randevu", 0),
        d.get("plan", 0),
        d.get("kayit", 0),
        d.get("takip", 0),
        d.get("hayir", 0),
        d.get("is_ariyor", 0),
        linkedin_url=d.get("linkedin_url", None),
        durum=d.get("durum", "")
    )

    return jsonify({
        "ok": ok,
        "error": None if ok else "Aday eklenmedi. Ayni LinkedIn adresi/kaynak hash zaten kayitli, aday bloklu veya kayit sirasinda hata olustu. Ayrinti icin Flask konsolunu kontrol edin."
    })

@bp.route("/<int:aday_id>", methods=["GET"])
def kart(aday_id):
    data = aday_karti_getir(aday_id)

    if data is None:
        return jsonify({
            "ok": False,
            "error": "Aday bulunamadı."
        }), 404

    return jsonify({
        "ok": True,
        "data": data
    })


@bp.route("/<int:aday_id>/profil", methods=["PUT"])
def profil_guncelle(aday_id):
    d = request.get_json() or {}

    ok = aday_profil_guncelle(
        aday_id,
        d.get("telefon", ""),
        d.get("email", ""),
        d.get("adres", "")
    )

    if not ok:
        return jsonify({
            "ok": False,
            "error": "Aday profili bulunamadı."
        }), 404

    return jsonify({
        "ok": True,
        "message": "Aday bilgileri güncellendi."
    })


@bp.route("/<int:aday_id>/gelisme", methods=["POST"])
def gelisme_ekle(aday_id):
    d = request.get_json() or {}
    
    tarih = str(d.get("tarih", "")).strip()
    olay_tipi = str(d.get("olay_tipi", "Not")).strip()
    olay_metni = str(d.get("olay_metni", "")).strip()
    durum = str(d.get("durum", "")).strip()
    
    
    # YENI: Randevu tarihi/saati
    randevu_tarihi = str(d.get("randevu_tarihi", "")).strip()
    randevu_saati = str(d.get("randevu_saati", "")).strip()
    
    if not olay_metni and olay_tipi not in ("Sadece Durum Değiştir", "Durum Değişikliği"):
        return jsonify({"ok": False, "error": "Gelisme aciklamasi bos."}), 400
    
    # v11: NET / yumusak hayir ayrimi (metin on kontrol)
    _metin_erken = (olay_metni or "").lower()
    _net_kelimeler = [
        "net hayır", "net hayir",
        "kesinlikle hayır", "kesinlikle hayir",
        "kesin hayır", "kesin hayir",
        "katiyen", "reddetti",
        "ilgilenmiyorum", "ilgilenmiyor", "ilgilenmedim",
        "istemiyorum", "bana uygun değil", "vazgeçtim"
    ]
    # "asla" kelimesini kelime siniri ile ara (basla, tasla gibi kelimeleri yakalamamak icin)
    import re
    net_hayir = 1 if any(k in _metin_erken for k in _net_kelimeler) or re.search(r'\basla\b', _metin_erken) else 0

    _yumusak_kelimeler = [
        "düşüneyim", "dusuneyim", "araştırayım", "arastirayim", "belki sonra", "başka zaman",
        "daha sonra", "şu an müsait değil", "musait degil", "ileride", "değerlendireyim", "bakalım",
        "çok yoğun", "cok yogun", "yoğun olduğunu", "yogun oldugunu", "meşgul", "mesgul"
    ]
    yumusak_hayir = 1 if any(k in _metin_erken for k in _yumusak_kelimeler) and not net_hayir else 0

    # v18.35: Huni (Surec) Adimlarini Olay Tipinden Oner
    onerilen_huni = ""
    # v18.38: Metin her zaman Olay Tipinden daha onceliklidir (Kisa Kodlarla)
    metin_alt = (olay_metni or "").lower()
    
    if "kayıt olacağını" in metin_alt or "kayıt oldu" in metin_alt or "kaydoldu" in metin_alt or "kayıt yapıldı" in metin_alt:
        onerilen_huni = "sg" # Sözleşme/Kayıt Başarılı
    elif "plan anlattım" in metin_alt or "planı anlattım" in metin_alt or "sunum yaptım" in metin_alt:
        onerilen_huni = "takip" # Plan yapıldıysa bir sonraki adım takip
    elif "Kayıt" in olay_tipi:
        onerilen_huni = "sg"
    elif "Plan" in olay_tipi or "Sunum" in olay_tipi:
        onerilen_huni = "takip"
    elif "Takip" in olay_tipi or "ulaşamadım" in metin_alt:
        onerilen_huni = "takip"
    elif "Randevu" in olay_tipi or "Davet" in olay_tipi:  # v19 Davet Not Fix
        _ilerleme = ["plan", "sunum", "randevu", "toplantı", "toplanti", "zoom", "görüşme", "gorusme"]
        if any(k in metin_alt for k in _ilerleme) or randevu_tarihi or randevu_saati:
            onerilen_huni = "sicak"
        else:
            onerilen_huni = "aktif"

    if onerilen_huni:
        # v20 A3.4: Ham kodu tam ada cevir (sicak -> 🔥 Sıcak vb.)
        durum = _statu_adi(onerilen_huni)
    # Blok çıkarımı: durum "Blok" içeriyorsa VEYA NET hayir denmisse blok=1
    blok_param = 0
    if durum and ("blok" in durum.lower() or "⛔" in durum):
        blok_param = 1
    if net_hayir == 1:
        blok_param = 1
        
    # v18: SQL Yumusak Hayir -> DeepFreeze
    # v20 A4 FIX: Eger onerilen_huni varsa (plan, kayit vb.), yumusak hayir onu EZEMEZ.
    if yumusak_hayir == 1 and net_hayir == 0 and not onerilen_huni:
        durum = _statu_adi("deepfreeze")
        print(f"[SQL] Yumusak hayir tespit edildi. Durum DeepFreeze yapildi.")
    ok, msg = aday_gelisme_ekle(
        aday_id, tarih, olay_tipi, olay_metni, durum, blok_param
    )
    
    if not ok:
        return jsonify({"ok": False, "error": msg}), 404
    
    # ═══════════════════════════════════════════════════════════
    # v18: AI Intent Analizi (Arka Plan)
    # ═══════════════════════════════════════════════════════════
    import threading
    
    def _ai_analiz_thread(a_id, o_tipi, o_metni):
        try:
            from core.database import _conn, ADAY_DB
            from core.ai_intent import analiz_et
            with _conn(ADAY_DB) as conn:
                conn.row_factory = sqlite3.Row
                a = conn.execute("SELECT isim FROM adaylar WHERE id=?", (a_id,)).fetchone()
                p = conn.execute("SELECT durum FROM aday_profil WHERE aday_id=?", (a_id,)).fetchone()
                
                isim = a["isim"] if a else "Aday"
                m_durum = p["durum"] if p else "Değerlendirilecek"
                
                ai_sonuc = analiz_et(isim, o_tipi, o_metni, m_durum)
                
                if ai_sonuc and "onerilen_durum" in ai_sonuc:
                    conn.execute(
                        "UPDATE aday_profil SET ai_oneri_durum=?, ai_oneri_not=? WHERE aday_id=?",
                        (ai_sonuc.get("onerilen_durum"), ai_sonuc.get("ai_not"), a_id)
                    )
                    conn.commit()
                    print(f"[AI ONERI] {isim} icin: {ai_sonuc.get('onerilen_durum')}")
        except Exception as e:
            print(f"[AI TETIKLEME] Arka plan hatasi: {e}")

    threading.Thread(target=_ai_analiz_thread, args=(aday_id, olay_tipi, olay_metni), daemon=True).start()
    # ═══════════════════════════════════════════════════════════
    
    # ═══════════════════════════════════════════════════════════
    # OLAY TIPINDEN CHECKBOX CIKARIMI
    # ═══════════════════════════════════════════════════════════
        
    davet = 0
    plan = 0
    kayit = 0
    hayir = 0
    takip = 0
    randevu = 0
    # ═══════════════════════════════════════════════════════════
    # OLAY TIPINDEN CHECKBOX CIKARIMI (config.OLAY_TIPLERI'ndan)
    # ═══════════════════════════════════════════════════════════
    # RANDEVU TARIHI/SAATI DOLUYSA randevu=1
    if randevu_tarihi or randevu_saati:
        randevu = 1
    
    metin = olay_metni.lower()
    
    # OLAY TIPINDEN (birincil) — HTML value ile birebir eslesir
    for _t in OLAY_TIPLERI:
        if _t["html_value"] == olay_tipi:
            _b = _t["bayrak"]
            if _b == "davet":
                davet = 1
            elif _b == "plan":
                plan = 1
            elif _b == "takip":
                takip = 1
            elif _b == "kayit":
                kayit = 1
            elif _b == "hayir":
                hayir = 1
            break
    
    # METINDEN (ikincil - fallback) — kullanicinin serbest metnine gore
    # v20 A4 Fix: "plan" kelimesi olumsuzlama iceriyorsa (plan yok, plan anlatmadim) plan=1 yapma.
    if ("plan" in metin or "sunum" in metin) and not any(neg in metin for neg in ["plan yok", "plan anlatmadım", "plan anlatmadim", "sunum yapmadım", "sunum yapmadim"]):
        plan = 1
    if "plan anlatıldı" in metin or "plan anlatildi" in metin:
        plan = 1
    if "kayıt yapıldı" in metin or "kayit yapildi" in metin or "kayıt oldu" in metin or "kayit oldu" in metin:
        kayit = 1
    if "davet yapıldı" in metin or "davet yapildi" in metin:
        davet = 1
    if "hayır dedi" in metin or "hayir dedi" in metin or "reddetti" in metin:
        hayir = 1
    if "randevu oluştu" in metin or "randevu olustu" in metin:
        randevu = 1    

    
    # ═══════════════════════════════════════════════════════════
    # adaylar tablosunu guncelle
    # ═══════════════════════════════════════════════════════════
    try:
        conn = sqlite3.connect(str(ADAY_DB))
        c = conn.cursor()
        
        updates = []
        params = []
        if davet == 1:
            updates.append("davet = 1")
        if plan == 1:
            updates.append("plan = 1")
        if kayit == 1:
            updates.append("kayit = 1")
        if hayir == 1:
            updates.append("hayir = 1")
        if takip == 1:
            updates.append("takip = 1")
        if randevu == 1:
            updates.append("randevu = 1")
        if randevu_tarihi:
            updates.append("randevu_tarihi = ?")
            params.append(randevu_tarihi)
        if randevu_saati:
            updates.append("randevu_saati = ?")
            params.append(randevu_saati)
        
        if updates:
            sql = f"UPDATE adaylar SET {', '.join(updates)} WHERE id = ?"
            params.append(aday_id)
            c.execute(sql, tuple(params))
            conn.commit()
            print(f"[SYNC] Aday {aday_id} -> {updates}")
        else:
            print(f"[SYNC] Aday {aday_id} -> degisiklik yok")
        
        conn.close()
    except Exception as e:
        print(f"[UYARI] Checkbox sync hatasi: {e}")
    
    # ═══════════════════════════════════════════════════════════
    # OTOMATIK STATU GECISI
    # ═══════════════════════════════════════════════════════════
    try:
        from core.database import aday_durum_otomatik_guncelle
        aday_durum_otomatik_guncelle(
            aday_id,
            davet=davet, plan=plan, kayit=kayit, hayir=hayir,
            net_hayir=net_hayir
        )
    except Exception as e:
        print(f"[UYARI] Otomatik statu hatasi: {e}")
    
    return jsonify({"ok": True, "message": msg})


@bp.route("/<int:aday_id>", methods=["DELETE"])
def sil(aday_id):
    aday_sil(aday_id)
    return jsonify({"ok": True})


@bp.route("/hepsi", methods=["DELETE"])
def hepsini_sil():
    tum_adaylari_sil()
    return jsonify({"ok": True})



@bp.route("/<int:aday_id>/linkedin", methods=["PUT"])
def linkedin_guncelle(aday_id):
    """Adayin LinkedIn URL'sini gunceller."""
    from core.database import aday_linkedin_guncelle
    d = request.get_json() or {}
    linkedin_url = str(d.get("linkedin_url", "")).strip()

    if not linkedin_url:
        return jsonify({"ok": False, "error": "URL bos olamaz."}), 400

    ok = aday_linkedin_guncelle(aday_id, linkedin_url)

    if not ok:
        return jsonify({"ok": False, "error": "Aday bulunamadi."}), 404

    return jsonify({"ok": True, "message": "LinkedIn URL guncellendi."})



@bp.route("/<int:aday_id>/otomatik-durum", methods=["POST"])
def otomatik_durum(aday_id):
    """Checkbox'lara gore statuyu otomatik gunceller."""
    d = request.get_json() or {}

    # v19 AI Onay Fix
    if "durum" in d and d["durum"]:
        try:
            from core.database import _conn, ADAY_DB
            durum_str = d["durum"]
            
            # AI Onerilerini Sistem Statülerine Esle
            if "Randevu" in durum_str or "Plan" in durum_str or "Sıcak" in durum_str:
                durum_str = "🔥 Sıcak"
            elif "Takip" in durum_str:
                durum_str = "🔔 Takip"
            elif "Kayıt" in durum_str or "SG" in durum_str:
                durum_str = "🎓 SG"
            elif "Olumsuz" in durum_str:
                durum_str = "⛔ Blok"
            elif "Değerlendirilecek" in durum_str:
                durum_str = "⚪ Değerlendirilecek"
            elif "Aktif" in durum_str:
                durum_str = "🟢 Aktif"
            else:
                durum_str = "🟢 Aktif"

            with _conn(ADAY_DB) as c:
                c.execute("UPDATE aday_profil SET durum = ?, ai_oneri_durum = NULL, ai_oneri_not = NULL WHERE aday_id = ?", (durum_str, aday_id))
                c.commit()
            return jsonify({"ok": True, "degisti": True, "yeni_durum": durum_str})
        except Exception as e:
            return jsonify({"ok": False, "error": str(e)}), 500
    
    degisti = aday_durum_otomatik_guncelle(
        aday_id,
        davet=int(d.get("davet", 0)),
        plan=int(d.get("plan", 0)),
        kayit=int(d.get("kayit", 0)),
        hayir=int(d.get("hayir", 0))
    )
    
    return jsonify({"ok": True, "degisti": degisti})


@bp.route("/bloklu", methods=["GET"])
def bloklu_listele():
    """Bloklu adaylari listeler (ana listede gizli)."""
    from core.database import bloklu_adaylari_getir
    return jsonify(bloklu_adaylari_getir())


@bp.route("/<int:aday_id>/blok-kaldir", methods=["PUT"])
def blok_kaldir(aday_id):
    """Blok kaydini kaldirir, aday ana listeye doner."""
    from core.database import aday_blok_kaldir
    ok = aday_blok_kaldir(aday_id)
    if not ok:
        return jsonify({"ok": False, "error": "Aday bulunamadi."}), 404
    return jsonify({"ok": True, "message": "Blok kaldirildi."})



# --- v18 Takvim ve Randevu API'leri (Blueprint) ---
from core.database import _conn, ADAY_DB

@bp.route('/takvim-isaretle', methods=['POST'])
def api_takvim_isaretle():
    data = request.get_json()
    aday_id = data.get('aday_id')
    if not aday_id: return jsonify({"error": "ID yok"}), 400
    try:
        with _conn(ADAY_DB) as c:
            c.execute("UPDATE adaylar SET takvime_eklendi = 1 WHERE id = ?", (aday_id,))
            c.commit()
        return jsonify({"ok": True})
    except Exception as e:
        return jsonify({"error": str(e)}), 500

@bp.route('/randevu-iptal', methods=['POST'])
def api_randevu_iptal():
    data = request.get_json()
    aday_id = data.get('aday_id')
    if not aday_id: return jsonify({"error": "ID yok"}), 400
    try:
        with _conn(ADAY_DB) as c:
            c.execute("UPDATE adaylar SET randevu_tarihi = NULL, randevu_saati = NULL, takvime_eklendi = 0 WHERE id = ?", (aday_id,))
            c.commit()
        return jsonify({"ok": True})
    except Exception as e:
        return jsonify({"error": str(e)}), 500

# v19 Plan Bayrak Fix
