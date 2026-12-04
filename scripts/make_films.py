"""Render Kili Studio's three original silent, looping editorial films."""
from pathlib import Path
import math, subprocess
from PIL import Image, ImageDraw, ImageFont
import imageio_ffmpeg

root = Path(__file__).resolve().parents[1] / "Kili/Resources"
W,H=540,840
regular="/System/Library/Fonts/Supplemental/Georgia.ttf"
italic="/System/Library/Fonts/Supplemental/Georgia Italic.ttf"
sans="/System/Library/Fonts/Supplemental/Arial Bold.ttf"
def font(f,s): return ImageFont.truetype(f,s)
def ease(t): return (1-math.cos(math.pi*max(0,min(1,t))))/2
def frame(kind,t):
    schemes=[("#ebe3d4","#263b31"),("#e5d8c3","#453027"),("#e8d5d5","#472a43")]
    bg,ink=schemes[kind]
    im=Image.new("RGB",(W,H),bg)
    d=ImageDraw.Draw(im)
    d.line((29,68,511,68),fill=ink,width=1)
    d.text((29,37),"KILI   /   STUDIO",font=font(sans,17),fill=ink)
    d.text((510,40),["STILL LIFE","AT THE TABLE","COLOR NOTES"][kind],anchor="ra",font=font(sans,13),fill=ink)
    if kind==0:
        d.ellipse((123,530,445,581),fill="#cec4ac")
        for j,(reach,up) in enumerate([(-120,200),(-47,298),(86,240)]):
            f=ease((t*1.7-j*.23)*2.7)
            x,y=268+reach*f,423-up*f
            d.line((268,427,x,y),fill="#536343",width=4)
            for k in range(1,8):
                a=k/8; xx=268+(x-268)*a; yy=427+(y-427)*a
                side=1 if k%2 else -1
                d.polygon([(xx,yy),(xx+side*32*f,yy-22*f),(xx+side*14*f,yy-26*f)],fill=["#7b885d","#50664b"][k%2])
        d.rounded_rectangle((208,397,329,559),radius=44,fill="#b26349")
        d.ellipse((207,382,330,420),fill="#c88065")
        d.ellipse((221,390,315,409),fill="#774633")
    elif kind==1:
        d.rounded_rectangle((67,149,474,558),radius=65, fill="#bba084")
        d.rounded_rectangle((63,141,470,551),radius=65, fill="#e5bd9b")
        dx=int(34*(1-ease(t*3)))
        for r,c in [(144,"#ae826b"),(139,"#f3e9d4"),(114,"#dad0b8"),(108,"#ece2c9")]:
            d.ellipse((246-r+dx,345-r,246+r+dx,345+r),fill=c)
        dy=int(62*(1-ease((t-.23)*3)))
        d.polygon([(147,250+dy),(241,218+dy),(316,432+dy),(220,465+dy)],fill="#788069")
        for i in range(6):
            d.line((155+i*4,251+dy,228+i*4,454+dy), fill="#b6b59b",width=2)
        xx=403+int(50*(1-ease((t-.5)*3)))
        d.rounded_rectangle((xx,254,xx+7,453),radius=3,fill="#595048")
        d.ellipse((xx-10,227,xx+17,274),fill="#70655b")
    else:
        for j,(c,rr,x,y) in enumerate([("#a15c74",102,177,326),("#d39b56",84,314,262),("#677b73",110,335,406)]):
            v=ease((t-j*.17)*2.5); yy=y+30*(1-v)
            d.ellipse((x-rr,yy-rr,x+rr,yy+rr),fill=c)
            d.text((x,yy),["01","02","03"][j],font=font(italic,41),anchor="mm",fill="#fff0da")
    title=[("Stems in","three heights"),("Set a","softer table"),("A palette","from one hue")][kind]
    d.line((30,592,510,592),fill=ink)
    d.text((27,603),title[0],font=font(regular,53),fill=ink)
    d.text((27,659),title[1],font=font(italic,52),fill=ink)
    steps=[["Start with the tallest stem.","Add a lower stem at an angle.","Leave space between the leaves."],
           ["Place the plate off center.","Fold the linen on a diagonal.","Finish with a single spoon."],
           ["Choose a muted rose base.","Add a small warm accent.","Balance it with a cool green."]][kind]
    d.text((31,749),steps[min(2,int(t*3))],font=font(sans,19),fill=ink)
    return im

for i,name in enumerate(["Stems","Table","Palette"]):
    path=root/(name+".mp4")
    cmd=[imageio_ffmpeg.get_ffmpeg_exe(),"-hide_banner","-loglevel","error","-y","-f","rawvideo","-pix_fmt","rgb24","-s",f"{W}x{H}","-r","18","-i","-","-an","-c:v","libx264","-pix_fmt","yuv420p","-crf","21","-movflags","+faststart",str(path)]
    with subprocess.Popen(cmd,stdin=subprocess.PIPE) as encoder:
        for n in range(162):
            im=frame(i,n/162)
            encoder.stdin.write(im.tobytes())
        encoder.stdin.close()
        if encoder.wait(): raise RuntimeError("Film encoding failed.")
    frame(i,.8).save(root/(name+".jpg"),quality=91)

