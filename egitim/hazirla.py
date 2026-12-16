"""Uyanma modeli eğitimi için veri hazırlar (GitHub Actions'ta çalışır).
- MIT oda yankıları (HF) -> ./mit_rirs/*.wav (16 kHz)
- ACAV100M özelliklerinin ilk N satırı (17 GB'ın tamamı sığmaz) -> ./acav_parca.npy (başlık düzeltilir)
"""
import os, sys, struct, subprocess, ast
import numpy as np
import scipy.io.wavfile
import scipy.signal

def rir():
    from datasets import load_dataset
    os.makedirs("mit_rirs", exist_ok=True)
    ds = load_dataset("davidscripka/MIT_environmental_impulse_responses", split="train", streaming=True)
    n = 0
    for row in ds:
        a = row["audio"]; x = np.asarray(a["array"], dtype=np.float32)
        sr = a["sampling_rate"]
        if sr != 16000:
            x = scipy.signal.resample_poly(x, 16000, sr).astype(np.float32)
        scipy.io.wavfile.write(f"mit_rirs/{n:04d}.wav", 16000, (np.clip(x, -1, 1) * 32767).astype(np.int16)); n += 1
    print("rir", n)

def acav(satir):
    url = "https://huggingface.co/datasets/davidscripka/openwakeword_features/resolve/main/openwakeword_features_ACAV100M_2000_hrs_16bit.npy"
    bas = 128; boy = 16 * 96 * 2
    son = bas + satir * boy - 1
    subprocess.run(["curl", "-sSfL", "--retry", "5", "-r", f"0-{son}", "-o", "acav_parca.npy", url], check=True)
    with open("acav_parca.npy", "r+b") as f:
        b = f.read(bas)
        assert b[:6] == b"\x93NUMPY", b[:10]
        hl = struct.unpack("<H", b[8:10])[0]; assert 10 + hl == bas, hl
        d = ast.literal_eval(b[10:bas].decode("latin1").strip())
        print("asıl başlık", d)
        d["shape"] = (satir,) + tuple(d["shape"][1:])
        h = repr(d).encode("latin1"); h = h + b" " * (hl - len(h) - 1) + b"\n"
        assert len(h) == hl
        f.seek(10); f.write(h)
    x = np.load("acav_parca.npy", mmap_mode="r"); print("acav", x.shape, x.dtype, os.path.getsize("acav_parca.npy"))

def arkaplan(adet):
    """AudioSet (bal_train/00.parquet, ~690 MB) içindeki seslerden ilk N tanesini 16 kHz mono wav yapar -> ./arkaplan"""
    import pyarrow.parquet as pq
    url = "https://huggingface.co/datasets/agkphysics/AudioSet/resolve/main/data/bal_train/00.parquet"
    subprocess.run(["curl", "-sSfL", "--retry", "5", "-o", "as.parquet", url], check=True)
    os.makedirs("arkaplan", exist_ok=True)
    pf = pq.ParquetFile("as.parquet")
    print("şema", pf.schema_arrow)
    sutun = next(f.name for f in pf.schema_arrow if str(f.type).startswith("struct") and "bytes" in str(f.type))
    n = 0
    for grup in range(pf.num_row_groups):
        for a in pf.read_row_group(grup, columns=[sutun]).column(0).to_pylist():
            b = (a or {}).get("bytes")
            if not b: continue
            with open("gecici.bin", "wb") as f: f.write(b)
            r = subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", "gecici.bin", "-ar", "16000", "-ac", "1", f"arkaplan/{n:05d}.wav"])
            if r.returncode == 0: n += 1
            if n >= adet: break
        if n >= adet: break
    os.remove("as.parquet")
    print("arkaplan", n)

if __name__ == "__main__":
    if sys.argv[1] == "rir": rir()
    elif sys.argv[1] == "acav": acav(int(sys.argv[2]))
    elif sys.argv[1] == "arkaplan": arkaplan(int(sys.argv[2]))
