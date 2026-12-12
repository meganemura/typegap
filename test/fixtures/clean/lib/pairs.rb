# Destructuring a row can yield nil even when the row is always an array.
class Pairs
  def make(options)
    kinds = options.empty? ? [[nil, nil]] : ["a", "b"].product(["a", "b"])
    kinds.map do |first, second|
      first && :kept
    end
  end

  def labels(options)
    kinds = options.empty? ? [[nil, nil]] : ["a", "b"].product(["a", "b"])
    kinds.map do |first, second|
      labels = [first && :left, second && :right].compact
      labels.join
    end
  end

  def unpack(options)
    kinds = options.empty? ? [[nil, nil]] : ["a", "b"].product(["a", "b"])
    [
      kinds.map { |first,| first && :kept },
      kinds.map { |first, *rest| first && :kept },
      kinds.map { |first, *| first && :kept },
      kinds.map { |first, second| next first && :kept },
      kinds.map { _1 && _2 && :kept },
      kinds.map { |first, second| first && :kept if second },
      kinds.map { |first, second| [first && :kept, first && :later] }
    ]
  end

  def optional(pair)
    if (name, at = pair)
      [name, at]
    end
  end

  def lookup(pairs)
    (name, at = pairs["order"]) && [name, at]
  end
end
