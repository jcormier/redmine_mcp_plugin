# frozen_string_literal: true

require 'base64'

module RedmineMcp
  module Tools
    # The content of one attached file as a tool result. The attachment Resource
    # serves the same bytes, but a resource is selected by the client or its
    # user; a model that was handed an attachment id by get_issue has no way to
    # follow it in clients that do not bridge resources. Visibility is the
    # Resource's own rule (Resources.find_visible), checked on every call.
    #
    # What is returned depends on what a model can use: text as text, in parts;
    # an image as an image block; nothing for any other file, because base64 in
    # a model's context is cost without use.
    class GetAttachment < Base
      DEFAULT_TEXT_CHARS = 20_000
      MAX_TEXT_CHARS = 100_000

      # Raw bytes. Base64 adds a third, and model APIs refuse an image whose
      # encoded form passes about 5 MB.
      MAX_IMAGE_BYTES = 3 * 1024 * 1024

      tool_name 'get_attachment'
      title 'Get attachment'
      description 'Read an attached file by its attachment id (from the attachments of get_issue or ' \
                  'get_wiki_page, or from an attachment link). A text file is returned as text; read a ' \
                  'long one in parts with offset and limit. A PNG, JPEG, GIF or WebP image is returned ' \
                  'as an image. For any other file only its metadata and a download link for the user ' \
                  'are returned.'
      input_schema(
        'type' => 'object',
        'properties' => {
          'attachment_id' => { 'type' => 'integer', 'minimum' => 1, 'description' => 'Attachment id.' },
          'offset' => { 'type' => 'integer', 'minimum' => 0,
                        'description' => 'Text files: characters to skip. Defaults to 0.' },
          'limit' => { 'type' => 'integer', 'minimum' => 1, 'maximum' => MAX_TEXT_CHARS,
                       'description' => "Text files: the most characters to return. Defaults to #{DEFAULT_TEXT_CHARS}." }
        },
        'required' => %w[attachment_id],
        'additionalProperties' => false
      )

      # The file's container decides the permission, so there is none to declare
      # for discovery. A token too narrow for a file its user's roles show them is
      # challenged for the container's scope; any other attachment id needs
      # nothing here and is answered by the tool as not visible.
      def self.required_permissions(arguments = {}, user: User.current)
        [Resources.step_up_permission(arguments['attachment_id'], user)].compact
      end

      private

      def perform(arguments)
        id = arguments['attachment_id']
        attachment = Resources.find_visible(id, user)
        # The same message whether the id is unknown, hidden, or an upload that
        # is not attached yet.
        raise ToolError, "No visible attachment with id #{id}" if attachment.nil?

        if Resources.too_large?(attachment)
          raise ToolError, "Attachment #{attachment.id} is #{attachment.filesize} bytes, above the " \
                           "#{Resources::MAX_READ_BYTES}-byte limit of this tool. A user signed in to " \
                           "Redmine can download it at #{Resources.download_url(attachment)}"
        end

        bytes = File.binread(attachment.diskfile)
        attachment_row(attachment, "redmine://attachments/#{attachment.id}")
          .merge(attached_to: { type: attachment.container_type, id: attachment.container_id })
          .merge(content_of(attachment, bytes, arguments))
      end

      def content_of(attachment, bytes, arguments)
        if (mime = image_type(bytes))
          return image(attachment, bytes, mime)
        end

        text = text_of(attachment, bytes)
        return text_part(text, arguments) if text

        { kind: 'none',
          note: 'This file is not text or an image, so its content is not returned. A user signed in ' \
                'to Redmine can download it at human_download_url.' }
      end

      def image(attachment, bytes, mime)
        if [attachment.filesize.to_i, bytes.bytesize].max > MAX_IMAGE_BYTES
          return { kind: 'none',
                   note: "This image is too large to return (limit #{MAX_IMAGE_BYTES} bytes). A user " \
                         'signed in to Redmine can open it at human_download_url.' }
        end

        @image_block = { type: 'image', data: Base64.strict_encode64(bytes), mimeType: mime }
        { kind: 'image' }
      end

      def text_part(text, arguments)
        offset = arguments['offset'].to_i
        limit = [arguments['limit'].presence&.to_i || DEFAULT_TEXT_CHARS, MAX_TEXT_CHARS].min
        part = text[offset, limit] || ''
        { kind: 'text', text: part, offset: offset, returned: part.length, total_chars: text.length,
          has_more: offset + part.length < text.length }
      end

      # By the bytes, not the stored content type: that comes from the uploader
      # or the file name, and a wrong one would hand the client an image it
      # cannot decode. The formats are the ones model APIs accept.
      def image_type(bytes)
        head = bytes.byteslice(0, 12).to_s.b
        return 'image/png' if head.start_with?("\x89PNG\r\n\x1A\n".b)
        return 'image/jpeg' if head.start_with?("\xFF\xD8\xFF".b)
        return 'image/gif' if head.start_with?('GIF87a'.b, 'GIF89a'.b)

        'image/webp' if head.start_with?('RIFF'.b) && head.byteslice(8, 4) == 'WEBP'.b
      end

      # Also by the bytes, so a log or source file stored under a binary content
      # type is still read. A file Redmine itself displays as text is converted
      # the way its own viewer does. A NUL byte rules text out, which keeps
      # UTF-16 from coming back as replacement characters.
      def text_of(attachment, bytes)
        return nil if bytes.include?("\0".b)

        text = bytes.dup.force_encoding(Encoding::UTF_8)
        return text if text.valid_encoding?

        Redmine::CodesetUtil.to_utf8_by_setting(bytes) if attachment.is_text?
      end

      def content_blocks(_payload)
        [@image_block].compact
      end
    end
  end
end
