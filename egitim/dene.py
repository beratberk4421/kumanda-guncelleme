"""Eğitilen modeli dener. 1) espeak-ng Türkçe (farklı ses motoru) 2) eğitimde hiç kullanılmayan Türkçe Piper sesi (fettah).
Sonda KABUL/RED özeti yazar."""
import sys, os, glob, subprocess, numpy as np, scipy.io.wavfile, onnxruntime as ort
from openwakeword.model import Model
yol = sys.argv[1]
s = ort.InferenceSession(yol)
print("giris", [(i.name, i.shape) for i in s.get_inputs()], "cikis", [(o.name, o.shape) for o in s.get_outputs()])
m = Model(wakeword_models=[yol], inference_framework="onnx")

def en_yuksek(x):
    x = np.concatenate([np.zeros(16000, np.int16), x.astype(np.int16), np.zeros(16000, np.int16)])
    m.reset(); en = 0.0
    for i in range(0, len(x) - 1280, 1280):
        p = m.predict(x[i:i + 1280]); en = max(en, max(p.values()))
    return en

def espeak(metin, ses="tr", hiz=160):
    subprocess.run(["espeak-ng", "-v", ses, "-s", str(hiz), "-w", "/tmp/d.wav", metin], check=True)
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", "/tmp/d.wav", "-ar", "16000", "-ac", "1", "/tmp/d16.wav"], check=True)
    return en_yuksek(scipy.io.wavfile.read("/tmp/d16.wav")[1])

print("== espeak-ng (eğitimde yok) ==")
olumlu_e, olumsuz_e = [], []
for metin, olumlu in [("Hatmi", 1), ("Hatmi, saat kaç", 1), ("Hey Hatmi", 1), ("Hatmi bir dakika sonra çay koymamı hatırlat", 1),
                      ("Hey Jarvis", 0), ("hatim", 0), ("Fatma", 0), ("Hatice", 0), ("hatta", 0), ("hadi", 0), ("hatırlat", 0),
                      ("yarın saat dokuzda hatırlat", 0), ("tamam mı", 0), ("merhaba nasılsın", 0), ("hamdi abi", 0)]:
    for ses in ("tr", "tr+m3", "tr+f2"):
        for hiz in (130, 170):
            p = espeak(metin, ses, hiz)
            (olumlu_e if olumlu else olumsuz_e).append(p)
            print(f"{metin!r:46} {ses:6} hız {hiz}: {p:.2f}")

print("== Türkçe Piper, eğitimde olmayan ses (fettah) ==")
def klasor(k):
    return [en_yuksek(scipy.io.wavfile.read(f)[1]) for f in sorted(glob.glob(f"tr-ses/{k}/*.wav"))]
pt, nt = klasor("positive_test"), klasor("negative_test")
ozet = []
for esik in (0.3, 0.5, 0.7):
    r_tr = np.mean([p >= esik for p in pt]) if pt else float("nan")
    f_tr = np.mean([p >= esik for p in nt]) if nt else float("nan")
    r_e = np.mean([p >= esik for p in olumlu_e]); f_e = np.mean([p >= esik for p in olumsuz_e])
    satir = f"eşik {esik}: fettah yakalama {r_tr:.0%} ({len(pt)} ses), fettah yanlış {f_tr:.0%} ({len(nt)}); espeak yakalama {r_e:.0%}, espeak yanlış {f_e:.0%}"
    print(satir); ozet.append(satir)
r5 = np.mean([p >= 0.5 for p in pt]) if pt else 0; f5 = np.mean([p >= 0.5 for p in nt]) if nt else 1
karar = "KABUL" if r5 >= 0.7 and f5 <= 0.05 else "RED"
print(f"SONUÇ {karar} (eşik 0.5: yakalama {r5:.0%} ≥ 70% ve yanlış {f5:.0%} ≤ 5% gerekli)")
