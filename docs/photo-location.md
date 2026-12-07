# Is a photo's location uploaded with it?

Companion to CLAUDE.md § Strict rules. No, for the photos a record takes: it is taken out of what is sent. This doc carries how, for which files, and what is left in.

A phone writes where a photo was taken into the file. Documents are public to clients by default (`documents_public_by_default`), so a photo of a receipt could tell a client where the user lives, and the stores make an app that collects it declare precise location.

## A photo loses its location as it is sent, in `photoBytesToSend`, and a file part is made only by `UploadSource`

`UploadSource.toMultipartFile` (both the file and the bytes form) and `ApiClient.uploadMultipartChunked` ask `photoBytesToSend` (`lib/data/services/upload_source.dart`) what to send. Every upload passes one of them: record documents however picked, dropped, pasted or shared in; a new record's documents; receipts; logos; DocuNinja; support images (`SupportApi` wraps its bytes in a `BytesUploadSource`). It happens at the send, not at the pick, so a row queued by an earlier version is covered, and receipt reading, the logo crop and previews read the original. The one image that isn't a file upload, one put into a visual invoice design as a data URL, calls it too. `test/lint/photo_location_wiring_test.dart` fails on a `MultipartFile` made anywhere else.

- **The user's file is never changed**, nor the app's copy of it, nor the bytes in an outbox row.
- **A doubtful block of metadata is sent exactly as it is; the photo's other blocks are still cleaned.** A block is one Exif, one XMP packet or one box; none holds an address into another, so leaving one costs the others nothing. Doubtful is a structure that makes no sense, a main or camera tag table that can't be read, or a table that overlaps what another tag uses. A file that can't be read or checked at all goes as it is: never a refused or lost upload. The log says how many parts couldn't be read, or the error's type, and never the file's name or contents.
- **A file that isn't a photo costs one 64-byte read.** The content decides, never the name.
- Past 40 MB (`kMaxPhotoBytes`; documents stop at 25) a photo is sent as it is, rather than held in memory.
- Over 256 KB the work runs in its own isolate, except on web, where there are none.

## The coordinates are overwritten where they lie, so nothing else moves

`lib/utils/photo_location.dart` decodes no pixels and unpacks nothing. Exif, MPF and HEIC are full of addresses counted from the start of a block or file, and a maker note has more that nobody documents, so removing bytes would mean finding and fixing all of them. Instead the length stays the same:

- **Exif**: the GPS entry leaves its table (the entries after it move up one, and the spare 12 bytes become zeros), and the GPS table and its values become zeros. A range that another tag also uses is kept, when that tag is of one of the 13 known types and its value lies inside the block (any other can't be read anyway). Nothing is written in the block's eight-byte header. The chain of tables ends at the thumbnail's: some cameras leave out the address that should follow it, and what is there instead is data. A pointer at something that isn't a GPS table loses the entry only. Dropping the entry, rather than leaving it pointing at an empty table, is what keeps strict readers happy: a table must not be empty (so one that held only the GPS gets a padding entry).
- **XMP**: each `GPS…` property (any prefix, so a drone's too) and `geo:lat` / `long` / `alt` becomes spaces, which keeps it XML.
- **A Motion Photo's video**: the coordinate box becomes an empty `free` box.
- **PNG**: a changed chunk's checksum is put right, unless it was wrong already.

| Format | Where it is looked for |
|---|---|
| JPEG | Exif, its thumbnail's Exif, XMP, extended XMP (joined across segments); the same again in every picture after the first one (MPF, HDR and depth images); the MP4 of a Motion Photo (`©xyz`, `loci`, QuickTime `location` keys) |
| PNG | `eXIf`; XMP in an `iTXt` chunk that isn't packed |
| WebP | the `EXIF` and `XMP ` chunks |
| HEIC / HEIF / AVIF | the Exif and XMP items, wherever `iloc` puts them; Samsung's `mpvd` video |

**TIFF and the raw formats built on it are not touched.** No record takes one (`kDocumentAllowedExtensions`), and they are where a mistake would cost the most: in a TIFF the pixels lie among the tags, at addresses a damaged file can get wrong, and a fuzzer found ones whose pixels changed. Packed PNG text isn't either: the format says not to pack XMP, and the `archive` package's web decoder unpacks everything before it checks a limit.

Time and memory are both limited, because a hostile file would be queued and tried again at every drain: steps per photo (`_budget`), the size of one block (`_maxExif` 2 MB, `_maxBlock` 16 MB) and the length of every list built from what the file says (`_maxParts`). A block past one is left as it is. Reading the photo itself is the large cost: about three times its size while it is sent, so at most 120 MB, at `kMaxPhotoBytes`. Bounds are checked by hand because an optimised web build may drop Dart's own.

## What is left in

- **Place names**: a city or landmark typed in a caption, IPTC or XMP, and the ones Panasonic and Nikon cameras write in their maker notes. Maker notes are never edited.
- **Coordinates in makers' own data**: FLIR thermal images, Insta360 and GoPro trailers.
- **Formats a record doesn't take, or that hardly ever hold it**: TIFF and raw files, JPEG XL, PSD, GIF, packed or hex-coded PNG text (ImageMagick's `Raw profile`).
- **Files that aren't photos**: videos, and photos inside a PDF or Office document.
- **A block that couldn't be read**, above: a damaged photo can keep its location.
- Photos the user picks for a signature or a logo are drawn again from their pixels, so they carry nothing anyway.

**Content Credentials (C2PA) stop matching.** They sign a hash of the file, so a photo that carries them and had a location reads as edited afterwards, which it was. The picture still shows.

Pinned by `test/utils/photo_location_test.dart` (real files from Apple's and Pillow's writers in `test/fixtures/photo_location/`, plus built, cut and fuzzed ones), `test/data/services/upload_photo_location_test.dart` and the lint above.
