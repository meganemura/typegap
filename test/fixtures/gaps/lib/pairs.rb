# A single parameter gets the whole row, and a string pair has no missing first element.
class Pairs
  def whole(options)
    kinds = options.empty? ? [[nil, nil]] : ["a", "b"].product(["a", "b"])
    kinds.map { |row| row && :kept }
  end

  def strings(options)
    options.product(options).map { |first, second| first && :kept }
  end

  def unpack(options)
    kinds = options.empty? ? [[nil, nil]] : ["a", "b"].product(["a", "b"])
    kinds.each_with_index { |row, index| row && :kept }
    kinds.map do |first, second|
      first = "present"
      first && :kept
    end
  end

  def required(pair)
    (name, at = pair) && [name, at]
  end
end
