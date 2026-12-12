# Parentheses do not change a known type.
class Lookups
  def first_claim
    claims = nil
    claim = (claims.is_a?(Array) ? claims[0] : nil)
    claim
  end

  def decide(answers, index)
    given = answers[index]
    return :missing unless given
    return :write if given.nil?
    :wait
  end

  def replaced(table, ignored)
    answer = table["unknown"]
    return true if ignored || (answer = "new").empty? || answer.nil?
    false
  end
end
