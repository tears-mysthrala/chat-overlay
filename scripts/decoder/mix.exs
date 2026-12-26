defmodule MediaDecoder.MixProject do
  use Mix.Project

  def project do
    [
      app: :decoder,
      version: "0.1.0",
      elixir: "~> 1.20.5",
      releases: [decoder: [include_executables_for: [:unix]]]
    ]
  end

  def application, do: [extra_applications: [:crypto]]
end
