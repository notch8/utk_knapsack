# frozen_string_literal: true

# OVERRIDE IiifPrint 3.3.0 IiifPrint::ImageTool#convert, #jp2_to_tiff: deletes the JP2's intermediate TIFF once the conversion is done.
#   Remove once notch8/iiif_print#439 is released.
module IiifPrint
  module ImageToolDecorator
    def convert(*, **)
      super
    ensure
      FileUtils.rm_rf(@jp2_intermediate_dir) if @jp2_intermediate_dir
      @jp2_intermediate_dir = nil
    end

    private

    # A dir passed in belongs to a caller that deletes it itself.
    def jp2_to_tiff(source, dir = nil)
      return super if dir

      @jp2_intermediate_dir = Dir.mktmpdir
      intermediate_path = File.join(@jp2_intermediate_dir, 'intermediate.tif')
      `opj_decompress -i #{source} -o #{intermediate_path}`
      intermediate_path
    end
  end
end

IiifPrint::ImageTool.prepend(IiifPrint::ImageToolDecorator)
