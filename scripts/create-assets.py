from pathlib import Path
from PIL import Image, ImageDraw, ImageFont
import math
root=Path(__file__).resolve().parents[1]
# Programmatic app identity: simple original eye mark.
image=Image.new('RGB',(512,512),'#174e45');d=ImageDraw.Draw(image)
d.ellipse((80,160,432,352),outline='#d7ecac',width=22)
d.ellipse((190,190,322,322),fill='#d7ecac')
d.ellipse((224,224,288,288),fill='#174e45')
d.ellipse((267,214,287,234),fill='white')
for folder,size in [('mdpi',48),('hdpi',72),('xhdpi',96),('xxhdpi',144),('xxxhdpi',192)]:
    image.resize((size,size),Image.Resampling.LANCZOS).save(root/f'app/android/app/src/main/res/mipmap-{folder}/ic_launcher.png')
for name,size in [('Icon-192.png',192),('Icon-512.png',512),('Icon-maskable-192.png',192),('Icon-maskable-512.png',512)]:
    image.resize((size,size),Image.Resampling.LANCZOS).save(root/f'app/web/icons/{name}')
image.resize((32,32),Image.Resampling.LANCZOS).save(root/'app/web/favicon.png')
# A clearly artificial image for upload/size checks; no patient data or clinical image.
im=Image.new('RGB',(640,640),'#102c2a');p=ImageDraw.Draw(im)
for radius in range(240,10,-2):
    color=(int(70+radius*.3),int(45+radius*.15),25)
    p.ellipse((320-radius,300-radius,320+radius,300+radius),fill=color)
for angle in [-1.4,-.8,-.2,.3,.8,1.3,2,2.5,3.2,3.8]:
    points=[(390,290)]
    for step in range(1,12):
        r=step*18; points.append((390+math.cos(angle+.2*math.sin(step))*r,290+math.sin(angle)*r))
    p.line(points,fill='#512e23',width=4)
p.ellipse((365,265,415,315),fill='#deb980')
f=ImageFont.truetype('C:/Windows/Fonts/arial.ttf',22)
p.rectangle((0,555,640,640),fill='#ecf4ee')
p.text((30,573),'SYNTHETIC TEST IMAGE',font=f,fill='#174e45')
p.text((30,604),'NOT A CLINICAL IMAGE / NO PATIENT DATA',font=ImageFont.truetype('C:/Windows/Fonts/arial.ttf',15),fill='#174e45')
im.save(root/'demo/synthetic-upload.png')
print('Created original app icons and synthetic upload fixture.')
