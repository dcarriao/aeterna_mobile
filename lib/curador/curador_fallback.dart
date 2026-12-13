String montarContextoEnriquecidoFallback(
  String contextoOriginal,
  Iterable<String> respostas,
) {
  final buffer = StringBuffer();
  buffer.writeln(contextoOriginal);
  buffer.writeln();
  for (final resposta in respostas) {
    buffer.writeln(resposta);
    buffer.writeln();
  }
  return buffer.toString().trim();
}
