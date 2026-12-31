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
    suffix = File.extname(basename)
    extension = suffix.downcase

    if extension.empty?
      mime_type = io.try { |source| from_io?(source) } || FALLBACK_MIME_TYPE
      extension = mime_type == FALLBACK_MIME_TYPE ? ".bin" : MIME_TYPES.key_for(mime_type)
    else
      mime_type = from_extension?(extension) || FALLBACK_MIME_TYPE

      # 从右向左保留连续的已知后缀，不把普通文件名中的点一并保留。
      if MIME_TYPES.has_key?(extension)
        basename = File.basename(
          basename,
          suffix,
        )

        loop do
          suffix = File.extname(basename)

          break unless MIME_TYPES.has_key?(suffix.downcase)

          extension = "#{suffix.downcase}#{extension}"
          basename = File.basename(
            basename,
            suffix,
          )
        end
      end
    end

    {extension, mime_type}
  end

  private JPEG_SIGNATURE  = Bytes[0xff, 0xd8, 0xff, read_only: true]
  private PNG_SIGNATURE   = Bytes[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, read_only: true]
  private TIFF_SIGNATURES = {
    "II\x2a\x00".to_slice, "MM\x00\x2a".to_slice,
    "II\x2b\x00".to_slice, "MM\x00\x2b".to_slice,
  }
  private AVIF_BRANDS   = {"avif".to_slice, "avis".to_slice}
  private SVG_SIGNATURE = /\A(?:\x{FEFF})?\s*(?:<\?xml\s.*?\?>\s*)?(?:<!--.*?-->\s*)*<svg(?:\s|\/?>)/m

  private FILE_SIGNATURES = {
    {"fLaC".to_slice, "audio/flac"},
    {"%PDF-".to_slice, "application/pdf"},
    {"PK\x03\x04".to_slice, "application/zip"},
    {"PK\x05\x06".to_slice, "application/zip"},
    {"PK\x07\x08".to_slice, "application/zip"},
    {"\x1f\x8b\x08".to_slice, "application/gzip"},
    {"BZh".to_slice, "application/x-bzip2"},
    {"\xfd7zXZ\x00".to_slice, "application/x-xz"},
    {"\x28\xb5\x2f\xfd".to_slice, "application/zstd"},
    {"7z\xbc\xaf\x27\x1c".to_slice, "application/x-7z-compressed"},
    {"Rar!\x1a\x07\x00".to_slice, MIME_TYPES[".rar"]},
    {"Rar!\x1a\x07\x01\x00".to_slice, MIME_TYPES[".rar"]},
  }

  # 从 IO 当前位置读取最多 4 KiB 文件头，识别图片、文档、归档和音频。
  # 只识别类型，不验证文件完整性，也不清洗 SVG；未知类型返回 nil。
  def self.from_io?(io : IO) : String?
    header = Bytes.new(4096)
    bytes_read = io.read_greedy(header)
    header = header[0, bytes_read]

    if header.size >= 12
      return "image/jpeg" if header[0, 3] == JPEG_SIGNATURE
      return "image/png" if header[0, 8] == PNG_SIGNATURE
      return "image/gif" if header[0, 6].in?({"GIF87a".to_slice, "GIF89a".to_slice})
      return "image/webp" if header[0, 4] == "RIFF".to_slice && header[8, 4] == "WEBP".to_slice
      return "audio/wav" if header[0, 4] == "RIFF".to_slice && header[8, 4] == "WAVE".to_slice
      return "image/bmp" if header[0, 2] == "BM".to_slice
      return "image/tiff" if header[0, 4].in?(TIFF_SIGNATURES)

      # AVIF 只检查固定位置的主要品牌 avif / avis。
      return "image/avif" if header[4, 4] == "ftyp".to_slice && header[8, 4].in?(AVIF_BRANDS)
    end

    # 只比较文件头，不解压或区分 ZIP 内的 Office 等文档格式。
    FILE_SIGNATURES.each do |signature, mime_type|
      return mime_type if header.size >= signature.size && header[0, signature.size] == signature
    end

    # TAR 在偏移 257 处使用 ustar 标记，兼容 POSIX 和 GNU 变体。
    if header.size >= 263 && header[257, 6].in?({"ustar\x00".to_slice, "ustar ".to_slice})
      return "application/x-tar"
    end

    # SVG 从根标签识别，允许 UTF-8 BOM、XML 声明及前置注释。
    svg_header = String.new(header).scrub

    return "image/svg+xml" if SVG_SIGNATURE.matches?(svg_header)

    nil
  end
end
