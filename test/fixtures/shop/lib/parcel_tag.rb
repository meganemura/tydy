class ParcelTag
  def text = caption(1) + caption(:sale)

  private def caption(code) = code.to_s
end
