# Guards on lookups whose declared types can miss a runtime value.
class Lookups
  def first_claim(record)
    claims = record.is_a?(Hash) ? record["claims"] : nil
    claim = (claims.is_a?(Array) ? claims[0] : nil)
    claim
  end

  def asserted(record)
    claims = record.is_a?(Hash) ? record["claims"] : nil
    claim = (claims.is_a?(Array) ? claims[0] : nil) #: untyped
    claim
  end

  def decide(answers, index)
    given = answers[index]
    return :conflict if given && given != "ok"
    return :write if given.nil?
    :wait
  end

  def skip(table, ignored)
    answer = table["unknown"]
    return true if ignored || answer.nil?
    false
  end

  def add(nesting, absolute)
    outer = nesting.first
    nesting.unshift(absolute || outer.nil? ? "Child" : "#{outer}::Child")
  end

  def missing(table, required)
    answer = table["unknown"]
    return true if required && answer.nil?
    false
  end
end
