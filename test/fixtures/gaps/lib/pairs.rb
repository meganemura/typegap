# A single parameter gets the whole row, and a string pair has no missing first element.
class Pairs
  def whole(options)
    kinds = options.empty? ? [[nil, nil]] : ["a", "b"].product(["a", "b"])
    kinds.map { |row| row && :kept }
  end

  def strings(options)
    options.product(options).map { |first, second| first && :kept }
  end
end
