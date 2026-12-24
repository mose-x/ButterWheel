#!/usr/bin/env python3
# ButterWheel 图标 v2: 淡奶油底 + 贝塞尔曲线黄油滴（有机形态，非几何拼接）
import struct, zlib, math, base64, os

def bez(p, t):
    (x0,y0),(x1,y1),(x2,y2),(x3,y3) = p
    mt = 1-t
    return (mt**3*x0+3*mt*mt*t*x1+3*mt*t*t*x2+t**3*x3,
            mt**3*y0+3*mt*mt*t*y1+3*mt*t*t*y2+t**3*y3)

# 水滴：尖顶(0.5,0.10) → 右肩平滑鼓出 → 圆底 → 左肩收回尖顶
DROP_SEGS = [
    ((0.5,0.10),(0.52,0.30),(0.76,0.42),(0.76,0.62)),
    ((0.76,0.62),(0.76,0.79),(0.64,0.89),(0.5,0.89)),
    ((0.5,0.89),(0.36,0.89),(0.24,0.79),(0.24,0.62)),
    ((0.24,0.62),(0.24,0.42),(0.48,0.30),(0.5,0.10)),
]
DROP = []
for s in DROP_SEGS:
    for i in range(40):
        DROP.append(bez(s, i/40))
DROP.append(DROP[0])

def pd(x, y):
    best = 1e9
    for i in range(len(DROP)-1):
        ax,ay = DROP[i]; bx,by = DROP[i+1]
        dx,dy = bx-ax, by-ay
        L2 = dx*dx+dy*dy
        t = ((x-ax)*dx+(y-ay)*dy)/L2 if L2 > 0 else 0
        t = min(max(t,0),1)
        px,py = ax+t*dx, ay+t*dy
        d = (x-px)**2+(y-py)**2
        if d < best: best = d
    return math.sqrt(best)

def cov(d, half, aa=0.025):
    return min(max((half-d)/aa+0.5,0),1)

def write_png(path, w, h, rgba):
    raw = b''.join(b'\x00'+bytes(rgba[y*w*4:(y+1)*w*4]) for y in range(h))
    def chunk(tag, data):
        c = tag+data
        return struct.pack('>I',len(data))+c+struct.pack('>I',zlib.crc32(c))
    png = b'\x89PNG\r\n\x1a\n'
    png += chunk(b'IHDR', struct.pack('>IIBBBBB',w,h,8,6,0,0,0))
    png += chunk(b'IDAT', zlib.compress(raw,9))
    png += chunk(b'IEND', b'')
    open(path,'wb').write(png)

# —— 扫描线填充水滴掩码（高分辨率渲染再缩小=抗锯齿） ——
def drop_mask(size):
    mask = bytearray(size*size)
    n = len(DROP)-1
    for y in range(size):
        fy = (y+0.5)/size
        xs = []
        for i in range(n):
            ax,ay = DROP[i]; bx,by = DROP[i+1]
            if (ay <= fy < by) or (by <= fy < ay):
                xs.append(ax+(fy-ay)*(bx-ax)/(by-ay))
        xs.sort()
        for k in range(0, len(xs)-1, 2):
            x0 = max(int(math.ceil(xs[k]*size-0.5)), 0)
            x1 = min(int(math.floor(xs[k+1]*size-0.5)), size-1)
            for x in range(x0, x1+1):
                mask[y*size+x] = 255
    return mask

def box2(m, size):
    h = size//2
    out = bytearray(h*h)
    for y in range(h):
        for x in range(h):
            i = y*2*size+x*2
            out[y*h+x] = (m[i]+m[i+1]+m[i+size]+m[i+size+1])//4
    return out

print("rendering v2 app icon ...")
BIG = 2048
mask_big = drop_mask(BIG)
mask = box2(mask_big, BIG)          # 1024 抗锯齿掩码
SIZE = 1024
# 阴影掩码：偏移采样
offx, offy = int(SIZE*0.012), int(SIZE*0.018)
px = bytearray(SIZE*SIZE*4)
rad = SIZE*0.225; margin = SIZE*0.02
bg_top = (255,248,232); bg_bot = (250,228,178)   # 淡奶油黄
drop_top = (255,216,130); drop_bot = (240,170,70) # 蜂蜜琥珀滴
for y in range(SIZE):
    fy = (y+0.5)/SIZE
    for x in range(SIZE):
        fx = (x+0.5)/SIZE
        cx = cy = 0.5
        dx = abs(fx-cx)-(0.5-margin/SIZE-rad/SIZE)
        dy = abs(fy-cy)-(0.5-margin/SIZE-rad/SIZE)
        ox,oy = max(dx,0),max(dy,0)
        dr = math.hypot(ox,oy)+min(max(dx,dy),0)-rad/SIZE
        m = min(max(0.5-dr*SIZE,0),1)
        if m <= 0: continue
        t = fy
        r = bg_top[0]+(bg_bot[0]-bg_top[0])*t
        g = bg_top[1]+(bg_bot[1]-bg_top[1])*t
        b = bg_top[2]+(bg_bot[2]-bg_top[2])*t
        # 阴影
        sx, sy = x-offx, y-offy
        if 0 <= sx < SIZE and 0 <= sy < SIZE:
            a_sh = mask[sy*SIZE+sx]/255*0.22
            r = r+(190-r)*a_sh; g = g+(140-g)*a_sh; b = b+(60-b)*a_sh
        # 水滴（蜂蜜渐变）
        a_w = mask[y*SIZE+x]/255
        if a_w > 0:
            td = min(max((fy-0.10)/0.79,0),1)
            rd = drop_top[0]+(drop_bot[0]-drop_top[0])*td
            gd = drop_top[1]+(drop_bot[1]-drop_top[1])*td
            bd = drop_top[2]+(drop_bot[2]-drop_top[2])*td
            r = r+(rd-r)*a_w; g = g+(gd-g)*a_w; b = b+(bd-b)*a_w
            # 高光小椭圆
            q = math.hypot((fx-0.42)/0.055, (fy-0.47)/0.085)
            a_h = min(max((1-q)/0.25,0),1)*0.75*a_w
            r = r+(255-r)*a_h; g = g+(255-g)*a_h; b = b+(255-b)*a_h
        i = (y*SIZE+x)*4
        px[i]=int(r); px[i+1]=int(g); px[i+2]=int(b); px[i+3]=int(m*255)

def downscale(px, size, target):
    s = size//target
    out = bytearray(target*target*4)
    for oy in range(target):
        for ox in range(target):
            r=g=b=a=0
            for sy in range(s):
                for sx in range(s):
                    i = ((oy*s+sy)*size+ox*s+sx)*4
                    al = px[i+3]
                    r += px[i]*al; g += px[i+1]*al; b += px[i+2]*al; a += al
            o = (oy*target+ox)*4
            if a:
                out[o]=r//a; out[o+1]=g//a; out[o+2]=b//a; out[o+3]=a//(s*s)
    return out

os.makedirs("ButterWheel.iconset", exist_ok=True)
specs = [(16,"icon_16x16.png"),(32,"icon_16x16@2x.png"),(32,"icon_32x32.png"),
         (64,"icon_32x32@2x.png"),(128,"icon_128x128.png"),(256,"icon_128x128@2x.png"),
         (256,"icon_256x256.png"),(512,"icon_256x256@2x.png"),
         (512,"icon_512x512.png"),(1024,"icon_512x512@2x.png")]
cache = {1024: px}
for size, name in specs:
    if size not in cache:
        cache[size] = downscale(px, 1024, size)
    write_png(os.path.join("ButterWheel.iconset", name), size, size, cache[size])
write_png("butter_app_preview_v2.png", 256, 256, cache[256])
print("app icon v2 done")

# —— 菜单栏水滴描边（同款曲线） ——
def render_glyph(size, ss):
    px = bytearray(size*size*4)
    for oy in range(size):
        for ox in range(size):
            c = 0.0
            for sy in range(ss):
                for sx in range(ss):
                    c += cov(pd((ox+(sx+0.5)/ss)/size, (oy+(sy+0.5)/ss)/size), 0.04)
            px[(oy*size+ox)*4+3] = int(c/(ss*ss)*255)
    return px

g40 = render_glyph(40, 3)
write_png("butter_menubar_v2.png", 40, 40, g40)
open("butter_menubar_v2_b64.txt","w").write(base64.b64encode(open("butter_menubar_v2.png","rb").read()).decode())

# 预览（浅/深底）
g64 = render_glyph(64, 2)
W,H=150,80; sz=56; pad=10
buf=bytearray(W*H*3)
for y in range(H):
    for x in range(W):
        bg=(232,232,234) if x<75 else (44,44,46)
        gx=x-pad if x<75 else x-75-pad
        gy=y-(H-sz)//2
        a=0.0
        if 0<=gx<sz and 0<=gy<sz:
            a=g64[(min(int(gy*64/sz),63))*64*4+min(int(gx*64/sz),63)*4+3]/255
        ink=(20,20,22) if x<75 else (235,235,237)
        i=(y*W+x)*3
        buf[i]=int(bg[0]+(ink[0]-bg[0])*a)
        buf[i+1]=int(bg[1]+(ink[1]-bg[1])*a)
        buf[i+2]=int(bg[2]+(ink[2]-bg[2])*a)
def chunk(tag,data):
    c=tag+data
    return struct.pack('>I',len(data))+c+struct.pack('>I',zlib.crc32(c))
raw=b''.join(b'\x00'+bytes(buf[y*W*3:(y+1)*W*3]) for y in range(H))
png=b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',W,H,8,2,0,0,0))+chunk(b'IDAT',zlib.compress(raw,9))+chunk(b'IEND',b'')
open("butter_menubar_v2_preview.png","wb").write(png)
print("all done")
