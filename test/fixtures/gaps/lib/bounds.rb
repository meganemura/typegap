# A later assignment or a known length still makes the guard redundant.
class Bounds
  def reset(lines)
    last = lines.min
    lines[(last = 1)...(last ? last - 1 : nil)]
  end

  def definite(lines)
    last = (lines.length)
    last ? last - 1 : nil
  end
end
