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
end
