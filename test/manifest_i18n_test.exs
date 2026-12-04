defmodule Pepe.Plugins.ManifestI18nTest do
  @moduledoc """
  Every plugin's translations: the languages Pepe's dashboard has (Brazilian Portuguese,
  Portuguese from Portugal, Spanish), each naming only fields the Configure form has and
  leaving none of them out, so a form never shows half in one language and half in another.
  """
  use ExUnit.Case, async: true

  @languages ["es", "pt-BR", "pt-PT"]

  for path <- Path.wildcard(Path.expand("../*/manifest.json", __DIR__)) do
    manifest = path |> File.read!() |> Jason.decode!()

    if Map.has_key?(manifest, "i18n") do
      @manifest manifest
      test "#{manifest["name"]} is translated in full" do
        fields = Enum.map(@manifest["config"], & &1["key"])
        assert @manifest["i18n"] |> Map.keys() |> Enum.sort() == @languages

        for {language, block} <- @manifest["i18n"] do
          assert is_binary(block["description"]) and block["description"] != "", language
          assert Map.keys(block["config"]) -- fields == [], "#{language} names a field the form does not have"

          for field <- @manifest["config"], translated = block["config"][field["key"]] do
            for {part, text} <- translated do
              assert part in ["label", "hint"] and is_binary(text) and text != "", "#{language} #{field["key"]} #{part}"
            end

            # a ${ENV_VAR} mention in the English hint is kept, so the advice survives translation
            if String.contains?(field["hint"] || "", "${ENV_VAR}") and translated["hint"] do
              assert translated["hint"] =~ "${ENV_VAR}", "#{language} #{field["key"]}"
            end
          end
        end
      end
    end
  end
end
