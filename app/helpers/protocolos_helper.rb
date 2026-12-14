module ProtocolosHelper
  # Convierte {nombre}, {bebida}… en un hueco visible para que el barista lo llene al hablar.
  def protocol_text(text)
    parts = text.split(/(\{[^}]+\})/).map do |part|
      if part.start_with?("{") && part.end_with?("}")
        content_tag(:span, part[1..-2], class: "prot-blank")
      else
        ERB::Util.html_escape(part)
      end
    end
    safe_join(parts)
  end
end
