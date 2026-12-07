# Makes phone.webp and phone.avif with Pillow:
#   python3 test/fixtures/photo_location/make.py test/fixtures/photo_location
import sys

from PIL import Image

here = sys.argv[1]
image = Image.linear_gradient("L").resize((64, 64)).convert("RGB")
exif = Image.Exif()
exif[0x010F] = "Google"
exif[0x0110] = "Pixel 11"
exif[0x0112] = 6
exif.get_ifd(0x8769)[0x9003] = "2026:12:07 12:00:00"
gps = exif.get_ifd(0x8825)
gps[1], gps[2] = "N", (48.0, 51.0, 30.132)
gps[3], gps[4] = "E", (2.0, 17.0, 40.1316)
gps[29] = "2026:12:07"
xmp = b"""<?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>
<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
<rdf:Description rdf:about="" xmlns:exif="http://ns.adobe.com/exif/1.0/" xmlns:xmp="http://ns.adobe.com/xap/1.0/"
 xmp:CreatorTool="Pixel" exif:GPSLatitude="48,51.502N" exif:GPSLongitude="2,17.669E"/>
</rdf:RDF></x:xmpmeta><?xpacket end="w"?>"""
image.save(here + "/phone.webp", exif=exif, xmp=xmp, quality=60)
image.save(here + "/phone.avif", exif=exif, xmp=xmp, quality=60)
