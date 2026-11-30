import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import 'dashboard_service.dart';

const _azulEscuro = Color(0xFF173F68);
const _azul = Color(0xFF1976B9);
const _verde = Color(0xFF159A80);
const _coral = Color(0xFFD96B54);
const _turquesa = Color(0xFF1B9A9A);
const _violeta = Color(0xFF8064A2);
const _textoSuave = Color(0xFF667D95);

class DashboardFiltro extends StatelessWidget {
  const DashboardFiltro({
    super.key,
    required this.titulo,
    required this.chave,
    required this.valor,
    required this.valores,
    required this.aoMudar,
  });

  final String titulo;
  final Key chave;
  final String? valor;
  final List<String> valores;
  final ValueChanged<String?> aoMudar;

  @override
  Widget build(BuildContext context) => _filtro(
        titulo: titulo,
        chave: chave,
        valor: valor,
        valores: valores,
        aoMudar: aoMudar,
      );
}

class DashboardMensagem extends StatelessWidget {
  const DashboardMensagem({super.key, required this.mensagem, this.onRetry});

  final String mensagem;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => _mensagem(mensagem, onRetry: onRetry);
}

class DashboardIndicadoresCards extends StatelessWidget {
  const DashboardIndicadoresCards({super.key, required this.resumo});

  final DashboardResumo resumo;

  @override
  Widget build(BuildContext context) => _indicadores(resumo);
}

class DashboardSemana extends StatelessWidget {
  const DashboardSemana({super.key, required this.dias});

  final List<DiaSemanaResumo> dias;

  @override
  Widget build(BuildContext context) => _semana(dias);
}

class DashboardFaixas extends StatelessWidget {
  const DashboardFaixas({super.key, required this.faixas});

  final List<FaixaHorariaResumo> faixas;

  @override
  Widget build(BuildContext context) => _faixas(faixas);
}

class DashboardRanking extends StatelessWidget {
  const DashboardRanking({super.key, required this.linhas});

  final List<LinhaResumo> linhas;

  @override
  Widget build(BuildContext context) => _ranking(linhas);
}

Widget _filtro({
  required String titulo,
  required Key chave,
  required String? valor,
  required List<String> valores,
  required ValueChanged<String?> aoMudar,
}) {
  return SizedBox(
    width: 225,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(titulo,
            style: const TextStyle(
              color: _azulEscuro,
              fontWeight: FontWeight.w600,
              fontSize: 13,
            )),
        const SizedBox(height: 6),
        Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: const Color(0xFFCBD5E1)),
            borderRadius: BorderRadius.circular(8),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              key: chave,
              isExpanded: true,
              value: valor,
              items: valores
                  .map((item) => DropdownMenuItem(
                        value: item,
                        child: Text(item),
                      ))
                  .toList(),
              onChanged: valores.length > 1 ? aoMudar : null,
            ),
          ),
        ),
      ],
    ),
  );
}

Widget _mensagem(String mensagem, {VoidCallback? onRetry}) {
  return _painel(
    child: Row(
      children: [
        const Icon(Icons.info_outline, color: _azul),
        const SizedBox(width: 12),
        Expanded(
            child: Text(mensagem, style: const TextStyle(color: _azulEscuro))),
        if (onRetry != null)
          TextButton(
            onPressed: onRetry,
            child: const Text('Tentar novamente'),
          ),
      ],
    ),
  );
}

Widget _indicadores(DashboardResumo resumo) {
  final dados = resumo.indicadores;
  final itens = [
    (
      'Viagens programadas',
      dados.viagensProgramadas == null
          ? '—'
          : _inteiro(dados.viagensProgramadas!),
      Icons.event_note_outlined,
      _azul,
    ),
    (
      'Viagens realizadas',
      dados.viagensRealizadas == null
          ? '—'
          : _inteiro(dados.viagensRealizadas!),
      Icons.directions_bus_outlined,
      _verde,
    ),
    (
      'Quilometragem total',
      dados.quilometragemTotal == null
          ? '—'
          : '${_decimal(dados.quilometragemTotal!)} km',
      Icons.route_outlined,
      _turquesa,
    ),
    (
      'Passageiros',
      dados.totalPassageiros == null ? '—' : _inteiro(dados.totalPassageiros!),
      Icons.groups_outlined,
      _violeta,
    ),
  ];
  return LayoutBuilder(builder: (context, constraints) {
    final largura = constraints.maxWidth;
    final colunas = largura >= 1000
        ? 4
        : largura >= 560
            ? 2
            : 1;
    final larguraCard = (largura - (colunas - 1) * 14) / colunas;
    return Wrap(
      spacing: 14,
      runSpacing: 14,
      children: itens
          .map((item) => SizedBox(
                width: larguraCard,
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: const Color(0xFFD9E3EC)),
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x0A173F68),
                        blurRadius: 12,
                        offset: Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: item.$4.withOpacity(.12),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(item.$3, color: item.$4, size: 23),
                          ),
                          const Spacer(),
                          Container(
                            width: 28,
                            height: 4,
                            decoration: BoxDecoration(
                              color: item.$4,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(item.$1,
                          style: const TextStyle(
                              color: _textoSuave, fontSize: 13)),
                      const SizedBox(height: 5),
                      Text(item.$2,
                          style: const TextStyle(
                            color: _azulEscuro,
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          )),
                    ],
                  ),
                ),
              ))
          .toList(),
    );
  });
}

Widget _semana(List<DiaSemanaResumo> dias) {
  return _painel(
      child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _tituloPainel('Ritmo de viagens por dia',
          'Média de viagens realizadas em cada dia da semana, conforme os filtros'),
      const SizedBox(height: 12),
      if (dias.isEmpty)
        const SizedBox(
            height: 250,
            child:
                Center(child: Text('Sem dados para os filtros selecionados.')))
      else
        SizedBox(height: 270, child: BarChart(_dadosSemana(dias))),
    ],
  ));
}

BarChartData _dadosSemana(List<DiaSemanaResumo> dias) {
  final porDia = {for (final item in dias) item.diaSemana: item};
  final maior =
      dias.fold<double>(1, (atual, item) => math.max(atual, item.mediaViagens));
  final maxY = maior == 1 ? 2.0 : maior * 1.18;
  final intervaloY = math.max(1.0, (maxY / 4).ceilToDouble());
  const nomes = ['Seg', 'Ter', 'Qua', 'Qui', 'Sex', 'Sáb', 'Dom'];
  return BarChartData(
    minY: 0,
    maxY: maxY,
    alignment: BarChartAlignment.spaceAround,
    gridData: const FlGridData(drawVerticalLine: false),
    borderData: FlBorderData(show: false),
    barTouchData: BarTouchData(
      touchTooltipData: BarTouchTooltipData(
        getTooltipColor: (_) => Colors.white,
        tooltipBorderRadius: BorderRadius.circular(8),
        tooltipBorder: const BorderSide(color: Color(0xFFD9E3EC)),
        tooltipPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        fitInsideHorizontally: true,
        fitInsideVertically: true,
        getTooltipItem: (grupo, _, barra, __) {
          final item = porDia[grupo.x + 1];
          if (item == null) {
            return BarTooltipItem(
              '${nomes[grupo.x]}\nSem registros',
              const TextStyle(color: _azulEscuro, fontSize: 12),
            );
          }
          return BarTooltipItem(
            '${nomes[grupo.x]}\n'
            'Média: ${_decimal(barra.toY)} viagens/dia\n'
            'Em ${item.diasComDados} dia(s), total de ${_inteiro(item.totalViagens)}',
            const TextStyle(
              color: _azulEscuro,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          );
        },
      ),
    ),
    titlesData: FlTitlesData(
      topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
      rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
      leftTitles: AxisTitles(
          sideTitles: SideTitles(
        showTitles: true,
        reservedSize: 44,
        interval: intervaloY,
        getTitlesWidget: (valor, _) => Text(
          _rotuloEixo(valor),
          style: const TextStyle(fontSize: 10, color: _textoSuave),
        ),
      )),
      bottomTitles: AxisTitles(
          sideTitles: SideTitles(
        showTitles: true,
        reservedSize: 26,
        interval: 1,
        getTitlesWidget: (valor, _) {
          final indice = valor.toInt();
          if (indice < 0 || indice >= nomes.length) {
            return const SizedBox.shrink();
          }
          return Text(nomes[indice],
              style: const TextStyle(fontSize: 10, color: _textoSuave));
        },
      )),
    ),
    barGroups: [
      for (var i = 0; i < nomes.length; i++)
        BarChartGroupData(x: i, barRods: [
          BarChartRodData(
            toY: porDia[i + 1]?.mediaViagens ?? 0,
            color: _coral,
            width: 22,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(5)),
          ),
        ]),
    ],
  );
}

Widget _faixas(List<FaixaHorariaResumo> faixas) {
  return _painel(
      child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _tituloPainel('Faixas horárias', 'Número de viagens por faixa'),
      const SizedBox(height: 12),
      if (faixas.isEmpty)
        const SizedBox(
            height: 250,
            child: Center(
                child: Text('Sem dados de faixas horárias neste período.')))
      else ...[
        const SizedBox(height: 24),
        SizedBox(height: 250, child: BarChart(_dadosBarras(faixas))),
      ],
    ],
  ));
}

BarChartData _dadosBarras(List<FaixaHorariaResumo> faixas) {
  final maior =
      faixas.fold<int>(1, (atual, item) => math.max(atual, item.numeroViagens));
  final passo = math.max(1, (faixas.length / 6).ceil());
  final maxY = maior * 1.12;
  return BarChartData(
    maxY: maxY,
    alignment: BarChartAlignment.spaceAround,
    gridData: const FlGridData(drawVerticalLine: false),
    borderData: FlBorderData(show: false),
    titlesData: FlTitlesData(
      topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
      rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
      leftTitles: AxisTitles(
          sideTitles: SideTitles(
        showTitles: true,
        reservedSize: 44,
        interval: math.max(1, maxY / 4),
        getTitlesWidget: (valor, _) => Text(
          _rotuloEixo(valor),
          style: const TextStyle(fontSize: 10, color: _textoSuave),
        ),
      )),
      bottomTitles: AxisTitles(
          sideTitles: SideTitles(
        showTitles: true,
        reservedSize: 30,
        getTitlesWidget: (valor, _) {
          final indice = valor.toInt();
          if (indice < 0 || indice >= faixas.length || indice % passo != 0) {
            return const SizedBox.shrink();
          }
          final rotulo = faixas[indice].faixaHoraria;
          return Text(rotulo.length > 5 ? rotulo.substring(0, 5) : rotulo,
              style: const TextStyle(fontSize: 10, color: _textoSuave));
        },
      )),
    ),
    barGroups: [
      for (var i = 0; i < faixas.length; i++)
        BarChartGroupData(x: i, barRods: [
          BarChartRodData(
            toY: faixas[i].numeroViagens.toDouble(),
            color: _turquesa,
            width: faixas.length > 16 ? 10 : 18,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
          )
        ])
    ],
  );
}

Widget _ranking(List<LinhaResumo> linhas) {
  return _painel(
      child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _tituloPainel(
          'Linhas com mais viagens', 'Comparação das linhas no período'),
      const SizedBox(height: 18),
      if (linhas.isEmpty)
        const Text('Sem dados de linhas neste período.',
            style: TextStyle(color: _textoSuave))
      else
        for (final linha in linhas) ...[
          Row(children: [
            SizedBox(
                width: 90,
                child: Text('Linha ${linha.linha}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: _azulEscuro, fontWeight: FontWeight.w600))),
            const SizedBox(width: 10),
            Expanded(
                child: LinearProgressIndicator(
              value: linhas.first.numeroViagens == 0
                  ? 0
                  : linha.numeroViagens / linhas.first.numeroViagens,
              minHeight: 9,
              color: _azul,
              backgroundColor: const Color(0xFFE6EFF7),
              borderRadius: BorderRadius.circular(6),
            )),
            const SizedBox(width: 10),
            SizedBox(
                width: 65,
                child: Text(_inteiro(linha.numeroViagens),
                    textAlign: TextAlign.right,
                    style: const TextStyle(color: _azulEscuro))),
          ]),
          const SizedBox(height: 13),
        ],
    ],
  ));
}

Widget _tituloPainel(String titulo, String subtitulo) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(titulo,
            style: const TextStyle(
              color: _azulEscuro,
              fontWeight: FontWeight.bold,
              fontSize: 17,
            )),
        const SizedBox(height: 4),
        Text(subtitulo,
            style: const TextStyle(color: _textoSuave, fontSize: 12)),
      ],
    );

Widget _painel({required Widget child}) => Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFD9E3EC)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: child,
    );

String _inteiro(int valor) => valor.toString().replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => '.',
    );

String _decimal(double valor) {
  final partes = valor.toStringAsFixed(1).split('.');
  return '${_inteiro(int.parse(partes[0]))},${partes[1]}';
}

String _rotuloEixo(double valor) {
  if (valor >= 1000000) return '${(valor / 1000000).toStringAsFixed(1)} mi';
  if (valor >= 1000) return '${(valor / 1000).toStringAsFixed(0)} mil';
  return valor.toInt().toString();
}
