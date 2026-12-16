"""Eğitilen modeli dener: espeak-ng Türkçe sesiyle 'Hatmi ve karışabilecek sözler. En yüksek puanları yazar."""
import sys, subprocess, numpy as np, scipy.io.wavfile, onnxruntime as ort
from openwakeword.model import Model
yol = sys.argv[1]
s = ort.InferenceSession(yol)
print("giris", [(i.name, i.shape) for i in s.get_inputs()], "cikis", [(o.name, o.shape) for o in s.get_outputs()])
m = Model(wakeword_models=[yol], inference_framework="onnx")
def puan(metin, ses="tr", hiz=160):
    subprocess.run(["espeak-ng", "-v", ses, "-s", str(hiz), "-w", "/tmp/d.wav", metin], check=True)
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", "/tmp/d.wav", "-ar", "16000", "-ac", "1", "/tmp/d16.wav"], check=True)
    sr, x = scipy.io.wavfile.read("/tmp/d16.wav")
    x = np.concatenate([np.zeros(16000, np.int16), x.astype(np.int16), np.zeros(16000, np.int16)])
    m.reset(); en = 0.0
    for i in range(0, len(x) - 1280, 1280):
        p = m.predict(x[i:i + 1280]); en = max(en, max(p.values()))
    return en
for metin in ["Hatmi", "Hatmi, saat kaç", "Hey Hatmi", "Hatmi bir dakika sonra çay koymamı hatırlat", "Hey Jarvis", "hatim", "Fatma", "Hatice", "hatta", "hadi", "hatırlat", "yarın saat dokuzda hatırlat", "tamam mı", "merhaba nasılsın", "hamdi abi"]:
    for hiz in (130, 170):
        print(f"{metin!r:32} hız {hiz}: {puan(metin, hiz=hiz):.2f}")
