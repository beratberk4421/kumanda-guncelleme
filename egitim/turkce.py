"""Türkçe Piper sesleriyle "Hatmi" (olumlu) ve karışabilecek Türkçe sözler (olumsuz) üretir. 16 kHz mono wav.
Eğitim: dfki, fahrettin, eren (99eren99). Deneme (eğitimde HİÇ kullanılmaz): fettah.
Çıktı: cikti/hatmi/{positive_train,positive_test,negative_train,negative_test}/*.wav
"""
import os, sys, wave, random, subprocess, itertools
from piper import PiperVoice, SynthesisConfig

KOK = "cikti/hatmi"
SESLER = {"dfki": "sesler/dfki", "fahrettin": "sesler/fahrettin", "eren": "sesler/eren", "fettah": "sesler/fettah"}
EGITIM, DENEME = ["dfki", "fahrettin", "eren"], ["fettah"]
OLUMLU = ["Hatmi", "Hatmi.", "Hatmi!", "Hatmi?", "Hatmi,", "Hey Hatmi"]
OLUMSUZ = ["hatırlat", "hatırla", "Hamdi", "Hatice", "Hakan", "hadi", "hadi bakalım", "kanka", "hatta", "Fatma", "baba",
           "Hamit", "Mithat", "Hikmet", "Halil", "Hatay", "hayati", "hayat", "hatun", "hepsi", "hemen", "evet hadi",
           "tamam mı", "hatırladın mı", "hatır mı", "hatim", "Hatime", "haydi", "hani", "tamam", "Ahmet", "Mehmet", "abi",
           "bir dakika", "saat kaç", "hat", "Hasan", "Ali", "Emre", "Ayşe", "abla", "hocam", "hasta mı", "hatmetti",
           "matematik", "Mahmut", "bakalım mı", "hadi gel", "çiğ köfte", "kaç para", "afiyet olsun", "hesap", "atma",
           "katmer", "Hamdi abi", "tamam abi", "hayırlı olsun", "Hilmi", "buyurun", "hoş geldiniz", "acılı mı olsun",
           "dürüm", "porsiyon", "ayran", "hey Jarvis", "hey kanka", "hey abi", "hadi ya", "yok mu", "var mı", "atmış",
           "hatırımda", "mutfak", "hamur", "Kemal", "Hamza", "Hatem", "hızlı", "sakin ol", "takma kafana"]
UZUNLUK = [0.75, 0.85, 1.0, 1.15, 1.3, 1.5]
GURULTU = [(0.4, 0.3), (0.667, 0.8), (0.9, 1.0)]
PERDE = [0.8, 0.88, 0.95, 1.0, 1.06, 1.14, 1.25]
rnd = random.Random(42)
sesler = {ad: PiperVoice.load(yol + ".onnx", config_path=yol + ".json") for ad, yol in SESLER.items()}
sayac = itertools.count()

def yaz(ad, metin, ls, ns, nw, perde, klasor):
    v = sesler[ad]
    with wave.open("/tmp/tr.wav", "wb") as w:
        v.synthesize_wav(metin, w, syn_config=SynthesisConfig(length_scale=ls, noise_scale=ns, noise_w_scale=nw))
    sr = v.config.sample_rate
    af = "aresample=16000" if perde == 1.0 else f"asetrate={int(sr * perde)},aresample=16000,atempo={1 / perde:.4f}"
    hedef = f"{KOK}/{klasor}/{ad}_{next(sayac):06d}.wav"
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", "/tmp/tr.wav", "-af", af, "-ac", "1", "-ar", "16000",
                    "-sample_fmt", "s16", hedef], check=True)

for k in ["positive_train", "positive_test", "negative_train", "negative_test"]:
    os.makedirs(f"{KOK}/{k}", exist_ok=True)
# Olumlu, eğitim: her ses x uzunluk x gürültü x yazım x perde
for ad in EGITIM:
    for ls, (ns, nw), metin, p in itertools.product(UZUNLUK, GURULTU, OLUMLU, PERDE):
        yaz(ad, metin, ls, ns, nw, p, "positive_train")
# Olumlu, deneme: sadece fettah
for ls, (ns, nw), metin, p in itertools.product(UZUNLUK, GURULTU, OLUMLU, [0.9, 1.0, 1.12]):
    yaz("fettah", metin, ls, ns, nw, p, "positive_test")
# Olumsuz: her söz, her eğitim sesiyle 8 rastgele ayar; denemede fettah ile 2 ayar
for ad in EGITIM:
    for metin in OLUMSUZ:
        for _ in range(8):
            ns, nw = rnd.choice(GURULTU)
            yaz(ad, metin, rnd.choice(UZUNLUK), ns, nw, rnd.choice(PERDE), "negative_train")
for metin in OLUMSUZ:
    for _ in range(2):
        ns, nw = rnd.choice(GURULTU)
        yaz("fettah", metin, rnd.choice(UZUNLUK), ns, nw, rnd.choice([0.9, 1.0, 1.12]), "negative_test")
for k in ["positive_train", "positive_test", "negative_train", "negative_test"]:
    print(k, len(os.listdir(f"{KOK}/{k}")))
