"""Parça işlerinin özellik dosyalarını (parcalar/ozellik-*/X.npy) cikti/hatmi/X.npy olarak birleştirir."""
import glob, os
import numpy as np
os.makedirs("cikti/hatmi", exist_ok=True)
for ad in ["positive_features_train", "negative_features_train", "positive_features_test", "negative_features_test"]:
    yollar = sorted(glob.glob(f"parcalar/ozellik-*/{ad}.npy"))
    parcalar = [np.load(y) for y in yollar]
    for y, p in zip(yollar, parcalar):
        print(ad, y, p.shape, p.dtype)
    assert len({p.shape[1:] for p in parcalar}) == 1, "parçaların boyu farklı"
    x = np.concatenate(parcalar)
    np.save(f"cikti/hatmi/{ad}.npy", x)
    print("=>", ad, x.shape)
