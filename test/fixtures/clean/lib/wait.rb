class Wait
  def run(status)
    result = begin
      status
    rescue RuntimeError
      :timeout
    end #: Process::Status | :timeout
    result
  end
end
