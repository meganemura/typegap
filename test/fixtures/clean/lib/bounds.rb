# A minimum from an empty array is nil even inside a range.
class Bounds
  def parenthesized(lines)
    last = (lines.filter_map { |x| x if x > 1 }.min)
    last ? last - 1 : nil
  end

  def section(lines, index)
    last = lines.filter_map { |i| i if i > index }.min
    part = lines[(index - 1)...(last ? last - 1 : nil)] || []
    part
  end

  def read(path, lines, index)
    last = lines.filter_map { |i| i if i > index }.min
    part = File.readlines(path)[(index - 1)...(last ? last - 1 : nil)] || []
    part
  end

  def right(lines, index)
    last = lines.min
    lines[index..(last ? last - 1 : nil)]
  end
end
