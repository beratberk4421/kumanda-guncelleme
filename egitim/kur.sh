#!/bin/bash
# Uyanma modeli eğitimi için ortak kurulum (her iş bunu çalıştırır). 16 Ara v2: parçalı eğitim.
set -e
sudo apt-get update -qq && sudo apt-get install -y -qq espeak-ng ffmpeg libsndfile1 > /dev/null
pip install -q --index-url https://download.pytorch.org/whl/cpu torch==2.1.2 torchaudio==2.1.2
pip install -q "numpy<2" scipy pyyaml tqdm requests onnx onnxruntime==1.16.3 scikit-learn \
  mutagen==1.47.0 torchinfo==1.8.0 torchmetrics==1.2.0 speechbrain==0.5.14 audiomentations==0.33.0 \
  torch-audiomentations==0.11.0 acoustics==0.2.6 pronouncing==0.2.0 datasets==2.14.6 deep-phonemizer==0.0.19 \
  espeak-phonemizer webrtcvad soundfile librosa "pyarrow==14.0.2" "fsspec<=2023.10.0"
git clone -q --depth 1 https://github.com/dscripka/piper-sample-generator
if [ "${MODEL_GEREK:-1}" = "1" ]; then
  wget -q -O piper-sample-generator/models/en-us-libritts-high.pt https://github.com/rhasspy/piper-sample-generator/releases/download/v1.0.0/en-us-libritts-high.pt
fi
git clone -q --depth 1 https://github.com/dscripka/openWakeWord oww
pip install -q --no-deps -e ./oww
python - <<'PY'
# 1) DeepPhonemizer modelinin S3 adresi 403 veriyor: benzer sesli olumsuz örnek üretimi olmazsa atlanır.
p = 'oww/openwakeword/train.py'; s = open(p).read()
eski = 'adversarial_texts.extend(generate_adversarial_texts('
assert s.count(eski) == 2, s.count(eski)
s = s.replace(eski, 'adversarial_texts.extend(_guvenli(generate_adversarial_texts, ')
s = "def _guvenli(f, **k):\n    try:\n        return f(**k)\n    except Exception as e:\n        print('benzer sesli olumsuz ornekler atlandi:', e)\n        return []\n\n" + s
# 2) Parçalar aynı uzunlukta özellik üretsin (birleştirilebilsin) ve eğitim işinde ses klasörü olmadan çalışsın
eski = 'config["total_length"] = int(round(np.median(duration_in_samples)/1000)*1000) + 12000'
assert s.count(eski) == 1
s = s.replace(eski, 'config["total_length"] = config.get("sabit_uzunluk") or (int(round(np.median(duration_in_samples)/1000)*1000) + 12000)')
eski = '    for i in range(n):\n        sr, dat = scipy.io.wavfile.read(positive_clips'
assert s.count(eski) == 1
s = s.replace(eski, '    for i in range(0 if config.get("sabit_uzunluk") else n):\n        sr, dat = scipy.io.wavfile.read(positive_clips')
open(p, 'w').write(s)
# 3) Konuşmacılar sırayla değil rastgele seçilsin (eskiden 5000 örneğin hepsi ilk 6 konuşmacının karışımıydı);
#    her parça farklı tohumla farklı konuşmacılar alır.
p = 'piper-sample-generator/generate_samples.py'; s = open(p).read()
eski = 'speakers_iter = it.cycle(it.product(range(num_speakers), range(num_speakers)))'
assert s.count(eski) == 1
s = s.replace(eski, '''import random as _r
    _rng = _r.Random(int(os.environ.get("PARCA_TOHUM", "0")) * 7919 + len(str(output_dir)))
    def _rastgele():
        while True:
            yield (_rng.randrange(num_speakers), _rng.randrange(num_speakers))
    speakers_iter = _rastgele()''')
if 'import os' not in s.split('\n\n')[0] and '\nimport os' not in s:
    s = 'import os\n' + s
open(p, 'w').write(s)
print('yamalar tamam')
PY
R=oww/openwakeword/resources/models; mkdir -p $R
for f in embedding_model.onnx melspectrogram.onnx; do wget -q -O $R/$f https://github.com/dscripka/openWakeWord/releases/download/v0.5.1/$f; done
