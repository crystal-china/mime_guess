require "./mime_guess/version"
require "./mime_guess/mime_types"

# Extracted from crystal-china/FUD (MIT), commit 5fa33261ab4dd32f179685bfa7e6556b59d27b2a.
# The image signatures originated in crystal-china/website's src/utils/image_type.cr.
module MimeGuess
  FALLBACK_MIME_TYPE = "application/octet-stream"

  # 扩展名可以带点或不带点；未知类型返回 nil。
  def self.from_extension?(extension : String) : String?
    extension = extension.downcase
    extension = ".#{extension}" unless extension.starts_with?('.')

    MIME_TYPES[extension]?
  end

  # 只查询最后一个扩展名，不访问文件系统。
  def self.from_filename?(filename : String) : String?
    from_extension?(File.extname(filename))
  end

  # 从文件名或路径推断后缀和 MIME；无后缀时才读取调用者提供的 IO。
  def self.guess(filename : String, *, io : IO? = nil) : Tuple(String, String)
    basename = File.basename(filename)
    # suffix 是原始规范化之前的扩展名
    suffix = File.extname(basename)
    extension = suffix.downcase

    if extension.empty?
      return io.try { |source| detect(source) } || {".bin", FALLBACK_MIME_TYPE}
    end

    mime_type = MIME_TYPES[extension]?

    return {extension, FALLBACK_MIME_TYPE} unless mime_type

    # 从右向左保留连续的已知后缀，不把普通文件名中的点一并保留。
    basename = File.basename(
      basename,
      suffix,
    )

    loop do
      suffix = File.extname(basename)

      break if suffix.empty?

      normalized = suffix.downcase

      break unless MIME_TYPES.has_key?(normalized)

      extension = "#{normalized}#{extension}"
      basename = File.basename(
        basename,
        suffix,
      )
    end

    {extension, mime_type}
  end

  private JPEG_SIGNATURE  = Bytes[0xff, 0xd8, 0xff, read_only: true]
  private PNG_SIGNATURE   = Bytes[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, read_only: true]
  private TIFF_SIGNATURES = {
    "II\x2a\x00".to_slice, "MM\x00\x2a".to_slice,
    "II\x2b\x00".to_slice, "MM\x00\x2b".to_slice,
  }
  private AVIF_BRANDS = {"avif".to_slice, "avis".to_slice}

  private FILE_SIGNATURES = {
    {"fLaC".to_slice, {".flac", "audio/flac"}},
    {"FLV\x01".to_slice, {".flv", "video/x-flv"}},
    {"\x00\x00\x01\xba".to_slice, {".mpg", "video/mpeg"}},
    {"\x00\x00\x01\xb3".to_slice, {".m2v", "video/mpeg"}},
    {"\x30\x26\xb2\x75\x8e\x66\xcf\x11\xa6\xd9\x00\xaa\x00\x62\xce\x6c".to_slice, {".asf", "video/x-ms-asf"}},
    {"OggS\x00".to_slice, {".ogx", "application/ogg"}},
    {"%PDF-".to_slice, {".pdf", "application/pdf"}},
    {"PK\x03\x04".to_slice, {".zip", "application/zip"}},
    {"PK\x05\x06".to_slice, {".zip", "application/zip"}},
    {"PK\x07\x08".to_slice, {".zip", "application/zip"}},
    {"\x1f\x8b\x08".to_slice, {".gz", "application/gzip"}},
    {"BZh".to_slice, {".bz2", "application/x-bzip2"}},
    {"\xfd7zXZ\x00".to_slice, {".xz", "application/x-xz"}},
    {"\x28\xb5\x2f\xfd".to_slice, {".zst", "application/zstd"}},
    {"7z\xbc\xaf\x27\x1c".to_slice, {".7z", "application/x-7z-compressed"}},
    {"Rar!\x1a\x07\x00".to_slice, {".rar", "application/x-rar-compressed"}},
    {"Rar!\x1a\x07\x01\x00".to_slice, {".rar", "application/x-rar-compressed"}},
  }

  # 从 IO 当前位置读取最多 4 KiB 文件头，识别图片、文档、归档和媒体容器。
  # 只识别类型，不验证文件完整性；未知类型返回 nil。
  def self.from_io?(io : IO) : String?
    detect(io).try { |file_type| file_type[1] }
  end

  # 从完整的普通 ftyp box 推断格式，明确的主品牌优先，不扫描后续 box。
  private def self.from_ftyp?(header : Bytes) : Tuple(String, String)?
    return nil if header.size < 16 || header[4, 4] != "ftyp".to_slice

    box_size = IO::ByteFormat::BigEndian.decode(UInt32, header)

    return nil if box_size < 16 || box_size > header.size || box_size % 4 != 0

    case header[8, 4]
    when "avif".to_slice, "avis".to_slice
      return {".avif", "image/avif"}
    when "mp41".to_slice, "mp42".to_slice, "M4V ".to_slice
      return {".mp4", "video/mp4"}
    when "qt  ".to_slice
      return {".mov", "video/quicktime"}
    end

    offset = 16

    while offset < box_size
      return {".avif", "image/avif"} if header[offset, 4].in?(AVIF_BRANDS)

      offset += 4
    end

    nil
  end

  # 检测时直接选定标准后缀，避免反向查表及依赖 MIME 表的排列顺序。
  private def self.detect(io : IO) : Tuple(String, String)?
    header = Bytes.new(4096)
    bytes_read = io.read_greedy(header)
    header = header[0, bytes_read]

    # RIFF 格式需要访问偏移量 8～11 的数据
    # 这样只需要一次长度判断，后面的固定 Slice 访问都是安全的。
    if header.size >= 12
      return {".jpg", "image/jpeg"} if header[0, 3] == JPEG_SIGNATURE

      return {".png", "image/png"} if header[0, 8] == PNG_SIGNATURE

      return {".gif", "image/gif"} if header[0, 6].in?({"GIF87a".to_slice, "GIF89a".to_slice})

      if header[0, 4] == "RIFF".to_slice
        case header[8, 4]
        when "WEBP".to_slice
          return {".webp", "image/webp"}
        when "WAVE".to_slice
          return {".wav", "audio/wav"}
        when "AVI ".to_slice
          return {".avi", "video/x-msvideo"}
        end
      end

      return {".bmp", "image/bmp"} if header[0, 2] == "BM".to_slice

      return {".tiff", "image/tiff"} if header[0, 4].in?(TIFF_SIGNATURES)

      if (file_type = from_ftyp?(header))
        return file_type
      end
    end

    # 只比较文件头，不解压或区分 ZIP 内的 Office 等文档格式。
    FILE_SIGNATURES.each do |signature, file_type|
      return file_type if header.size >= signature.size && header[0, signature.size] == signature
    end

    # TAR 在偏移 257 处使用 ustar 标记，兼容 POSIX 和 GNU 变体。
    if header.size >= 263 && header[257, 6].in?({"ustar\x00".to_slice, "ustar ".to_slice})
      return {".tar", "application/x-tar"}
    end

    # 从首包开始检查四个 188 字节 TS 包头，不搜索任意偏移。
    if header.size >= 188 * 3 + 4
      transport_stream = 4.times.all? do |index|
        offset = index * 188

        header[offset] == 0x47 && (header[offset + 3] & 0x30) != 0
      end

      return {".ts", "video/mp2t"} if transport_stream
    end

    nil
  end
end
