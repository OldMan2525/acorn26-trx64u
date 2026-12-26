# Draws a mode 27 screen (640 x 480, 16 greys) from a RAM dump: screen.py <dump> <png>. The mouse pointer is not in the RAM.
import sys
from PIL import Image
r=open(sys.argv[1],'rb').read(); off=int(sys.argv[3],0) if len(sys.argv)>3 else 0
im=Image.new('L',(640,480)); px=im.load()
for y in range(480):
    for x in range(640):
        b=r[off+y*320+x//2]; px[x,y]=((b>>4 if x&1 else b&15)*17)
im.save(sys.argv[2])
