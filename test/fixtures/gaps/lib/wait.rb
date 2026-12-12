class Wait
  def run(status, fallback)
    result = begin
      status
    rescue RuntimeError
      fallback
    end #: Process::Status | :timeout
    result
  end
end
