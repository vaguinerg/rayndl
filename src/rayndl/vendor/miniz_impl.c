/* miniz_impl.c — rayndl's miniz build: DEFLATE/zlib only.
 * ZIP archive APIs and stdio helpers are disabled; CompressData/
 * DecompressData in coreutils.nim use mz_compress()/mz_uncompress()
 * (zlib format) plus tinfl for raw DEFLATE streams. */
#define MINIZ_NO_ARCHIVE_APIS
#define MINIZ_NO_STDIO
#include "miniz.c"
#include "miniz_tdef.c"
#include "miniz_tinfl.c"
