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
end
