"""Génère les icônes Android (mipmap) et Web à partir de assets/images/icon.png et logo.png (exécuté par GitHub Actions)."""
import os, glob
from PIL import Image
src = Image.open('assets/images/icon.png').convert('RGBA')
sizes = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192}
for d, px in sizes.items():
    p = f'android/app/src/main/res/mipmap-{d}'
    if os.path.isdir(p):
        im = src.resize((px, px), Image.LANCZOS)
        im.save(f'{p}/ic_launcher.png')
        for f in glob.glob(f'{p}/ic_launcher_round.png'):
            im.save(f)
if os.path.isdir('web'):
    os.makedirs('web/icons', exist_ok=True)
    for name, px in [('Icon-192.png', 192), ('Icon-512.png', 512), ('Icon-maskable-192.png', 192), ('Icon-maskable-512.png', 512)]:
        src.resize((px, px), Image.LANCZOS).save(f'web/icons/{name}')
    src.resize((64, 64), Image.LANCZOS).save('web/favicon.png')
print('icons ok')
