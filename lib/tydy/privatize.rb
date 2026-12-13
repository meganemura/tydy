# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A public method that only its own object calls, made private in the
  # def and in the signature. Every call that reaches it must have no
  # receiver or `self`; one with another receiver refuses it.
  class Privatize < Plan
    # @rbs rename: Rename
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    def initialize(rename, source, hierarchy) #: void
      super
      plan
      @blockers = @blockers.uniq
    end

    private

    def plan #: void
      return unless alone? && plain_places? && find_def
      definition = @def or return
      if @hierarchy.private?(target, [target.owner])
        return refuse(@def_path, definition.location.start_line, "#{target} is private already")
      end
      calls.each do |found|
        call = call_at(found) or next refuse(found.path, line_of(found), "the call is not a plain call")
        receiver = call.receiver
        next if receiver.nil? || receiver.is_a?(Prism::SelfNode)
        refuse(found.path, call.location.start_line, "the call has the receiver #{receiver.slice}, which a private method refuses",
          "call it from the object itself, or keep it public")
      end
      text = @source.text(@def_path)
      head = text.byteslice(line_start(text, definition.location.start_offset), definition.location.start_offset - line_start(text, definition.location.start_offset)).to_s
      return refuse(@def_path, definition.location.start_line, "the def shares its line with #{head.strip}") unless head.strip.empty?
      prefix =
        case definition.receiver
        when nil
          "private "
        when Prism::SelfNode
          # `private def self.x` calls Module#private(:x), which looks up an
          # instance method and raises NameError (or hides the wrong method).
          "private_class_method "
        else
          return refuse(@def_path, definition.location.start_line, "cannot privatize a singleton def with receiver #{definition.receiver.slice}")
        end
      edit(@def_path, definition.location.start_offset, definition.location.start_offset, prefix, "def")
      lines = signature_lines or return
      lines.each do |path, start, stop, line|
        indent = line[/\A\s*/].to_s
        rest = line.delete_prefix(indent).delete_prefix("public ")
        edit(path, start, stop, "#{indent}private #{rest}", "signature")
      end
    end
  end
end
