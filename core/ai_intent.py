# -*- coding: utf-8 -*-
import json
import ollama
from config import CHAT_MODEL, MODEL_CONTEXT_MAP, DEFAULT_NUM_CTX, KEEP_ALIVE

def analiz_et(isim, olay_tipi, olay_metni, mevcut_durum):
    """
    Gelişmeyi analiz eder ve öneri döner. (v20 A5 Fix: Ollama kütüphanesi ve num_ctx eklendi)
    """
    prompt = f"""Sen bir Network Marketing uzmanısın. Adayın adı: {isim}.
Mevcut durumu: {mevcut_durum}
Olay Tipi: {olay_tipi}
Not/Mesaj: "{olay_metni}"

Bu gelişmeyi analiz et. Adayla güven inşa etmek ve iş planı sunmak istiyoruz. 
ÖNEMLİ KURAL: Adayın mevcut durumunu ASLA düşürme! Eğer aday şu an "Sıcak", "Aktif", "Randevu Alındı", "Plan Sunuldu", "Takip Ediliyor" veya "Kayıt Yapıldı" statüsündeyse, bu statüyü korumalısın veya daha ileri bir statüye yükseltmelisin. "Değerlendirilecek" veya "Aktif" statüsüne düşüremezsin (net bir olumsuz ret olmadıkça).

Aşağıdaki kurallara göre sadece JSON çıktısı ver:
1. "niyet": (Olumlu, Olumsuz, Notr, Randevu_Talebi)
2. "onerilen_durum": (Sıcak, Aktif, Değerlendirilecek, Olumsuz, Takip, Kayıt Yapıldı)
   - "Sıcak": Görüşmeye/randevuya açık (ör: "konuşalım", "neden olmasın")
   - "Randevu Alındı": Net bir randevu tarihi/saati verildi.
   - "Plan Sunuldu": İş planı/zoom toplantısı yapıldı.
   - "Takip Ediliyor": Ulaşılamadı veya düşünme aşamasında.
   - "Kayıt Yapıldı": Aday sisteme/ekibe katıldı.
   - "Aktif": İletişim var ama net değil
   - "Olumsuz": İlgilenmiyor, net ret.
3. "ai_not": Kısa bir açıklama ve atılacak sonraki adım. (Örn: "Görüşmeye açık, hemen Zoom randevusu isteyin.")

ÇIKTI SADECE JSON OLMALIDIR, başka bir metin yazma:
{{
  "niyet": "...",
  "onerilen_durum": "...",
  "ai_not": "..."
}}
"""
    
    try:
        num_ctx = MODEL_CONTEXT_MAP.get(CHAT_MODEL, DEFAULT_NUM_CTX)
        response = ollama.chat(
            model=CHAT_MODEL,
            messages=[{"role": "user", "content": prompt}],
            options={"num_ctx": num_ctx, "temperature": 0.2},
            keep_alive=KEEP_ALIVE,
            format="json"
        )
        
        yanit = response["message"]["content"]
        # JSON temizligi (Bazen model markdown dönebilir)
        yanit = yanit.replace("```json", "").replace("```", "").strip()
        return json.loads(yanit)
        
    except Exception as e:
        print(f"[AI INTENT] Hata: {e}")
        return None
# v19 AI Prompt Fix

# v19 AI Oneri Esleme
