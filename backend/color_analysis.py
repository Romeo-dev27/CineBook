"""
color_analysis.py — Les 10 mesures de couleur d'une image (espace HSV).

Partagé par l'import TMDb de l'API et par data_pipeline.extract_colors, pour que les
films importés et les films du catalogue initial soient mesurés de la même façon.
La conversion est faite avec NumPy seul (sans OpenCV).
"""

from typing import Dict

import numpy as np

THUMBNAIL_SIZE = (200, 112)  # vignette analysée : rapide et représentative


def rgb_to_hsv(rgb: np.ndarray) -> np.ndarray:
    """Pixels RGB 0-255 vers H, S, V dans [0, 1]."""
    r, g, b = rgb[..., 0] / 255.0, rgb[..., 1] / 255.0, rgb[..., 2] / 255.0
    cmax = np.maximum(np.maximum(r, g), b)
    delta = cmax - np.minimum(np.minimum(r, g), b)
    saturation = np.divide(delta, cmax, out=np.zeros_like(delta), where=cmax != 0)

    hue = np.zeros_like(r)
    mask_r = (cmax == r) & (delta != 0)
    mask_g = (cmax == g) & (delta != 0)
    mask_b = (cmax == b) & (delta != 0)
    hue[mask_r] = ((g[mask_r] - b[mask_r]) / delta[mask_r]) % 6
    hue[mask_g] = (b[mask_g] - r[mask_g]) / delta[mask_g] + 2
    hue[mask_b] = (r[mask_b] - g[mask_b]) / delta[mask_b] + 4
    return np.stack([hue / 6.0, saturation, cmax], axis=-1)


def palette_metrics(pixels: np.ndarray) -> Dict[str, float]:
    """
    Mesures d'une image RGB : chaleur, froideur, luminosité, saturation, contraste,
    variété, parts sombre et vive, parts « teal » et « orange » (signature cinéma).
    """
    hsv = rgb_to_hsv(pixels)
    h, s, v = (hsv[..., i].flatten() for i in range(3))
    saturated = s > 0.15  # les gris n'ont pas de teinte significative
    masks = {
        "warmth": saturated & ((h < 0.19) | (h > 0.92)),
        "coolness": saturated & (h > 0.40) & (h < 0.75),
        "darkness_ratio": v < 0.35,
        "vividness_ratio": s > 0.65,
        "teal_ratio": saturated & (h > 0.46) & (h < 0.58),
        "orange_ratio": (s > 0.40) & (h > 0.04) & (h < 0.12),
    }
    values = {name: mask.mean() for name, mask in masks.items()}
    values.update(
        avg_brightness=v.mean(), avg_saturation=s.mean(), contrast=v.std(), colorfulness=s.std()
    )
    return {name: round(float(value), 4) for name, value in values.items()}
