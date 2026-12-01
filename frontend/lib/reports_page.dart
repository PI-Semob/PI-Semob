import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import 'reports_service.dart';

const _azulEscuro = Color(0xFF172554);
const _azulPrincipal = Color(0xFF1976B9);
const _cinzaTexto = Color(0xFF667D95);
const _fundoCard = Color(0xFFF8FAFD);
const _cores = [Color(0xFF1976B9), Color(0xFF00A878), Color(0xFF8B5CF6)];

class ReportsPage extends StatefulWidget {
  const ReportsPage(
      {super.key, this.service, this.revision = 0, this.accessToken});

  final RelatoriosService? service;
  final int revision;
  final String? accessToken;

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  late final RelatoriosService _service;
  ResumoRelatorios? _resumo;
  bool _carregando = true;
  bool _gerandoAnalise = false;
  String? _erro;
  String? _analiseIa;
  String? _erroAnaliseIa;
  int _consulta = 0;
  int _consultaAnalise = 0;
  String _campoPrevisao = 'viagens_realizadas';
  int _horizontePrevisao = 30;

  @override
  void initState() {
    super.initState();
    _service =
        widget.service ?? RelatoriosService(accessToken: widget.accessToken);
    _carregarResumo();
  }

  @override
  void didUpdateWidget(covariant ReportsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision) _carregarResumo();
  }

  @override
  void dispose() {
    super.dispose();
  }

  Future<void> _carregarResumo() async {
    final consulta = ++_consulta;
    _consultaAnalise++;
    setState(() {
      _carregando = true;
      _erro = null;
      _gerandoAnalise = false;
      _analiseIa = null;
      _erroAnaliseIa = null;
    });
    try {
      final resumo = await _service.resumo(
        granularidade: 'diaria',
      );
      if (!mounted || consulta != _consulta) return;
      setState(() {
        _resumo = resumo;
        _analiseIa = null;
        _erroAnaliseIa = null;
      });
    } on RelatoriosException catch (erro) {
      if (mounted && consulta == _consulta)
        setState(() => _erro = erro.mensagem);
    } finally {
      if (mounted && consulta == _consulta) setState(() => _carregando = false);
    }
  }

  List<Map<String, dynamic>> get _serie => _resumo?.serie ?? const [];

  List<Map<String, dynamic>> get _periodosOperacao =>
      _serie.where((p) => (p['dias_operacao'] as num? ?? 0) > 0).toList();

  List<(double, double)> _pares(String campoX, String campoY) {
    final resultado = <(double, double)>[];
    for (final p in _periodosOperacao) {
      final x = p[campoX];
      final y = p[campoY];
      if (x is num && y is num) resultado.add((x.toDouble(), y.toDouble()));
    }
    return resultado;
  }

  Map<String, dynamic> _relacao(
      String campoX, String campoY, String nomeX, String nomeY) {
    final pares = _pares(campoX, campoY);
    final n = pares.length;
    if (n < 2) return {'x': nomeX, 'y': nomeY, 'n': n};
    final mx = pares.fold<double>(0, (s, p) => s + p.$1) / n;
    final my = pares.fold<double>(0, (s, p) => s + p.$2) / n;
    var xx = 0.0, yy = 0.0, xy = 0.0;
    for (final p in pares) {
      xx += (p.$1 - mx) * (p.$1 - mx);
      yy += (p.$2 - my) * (p.$2 - my);
      xy += (p.$1 - mx) * (p.$2 - my);
    }
    final cov = xy / (n - 1);
    final r = xx == 0 || yy == 0 ? null : xy / math.sqrt(xx * yy);
    final b = xx == 0 ? null : xy / xx;
    final a = b == null ? null : my - b * mx;
    double? t, critical;
    if (r != null && n >= 3 && r.abs() < 1) {
      final df = n - 2;
      t = r * math.sqrt(df / (1 - r * r));
      const t95 = <int, double>{
        1: 12.706,
        2: 4.303,
        3: 3.182,
        4: 2.776,
        5: 2.571,
        6: 2.447,
        7: 2.365,
        8: 2.306,
        9: 2.262,
        10: 2.228,
        11: 2.201,
        12: 2.179,
        13: 2.160,
        14: 2.145,
        15: 2.131,
        16: 2.120,
        17: 2.110,
        18: 2.101,
        19: 2.093,
        20: 2.086,
        21: 2.080,
        22: 2.074,
        23: 2.069,
        24: 2.064,
        25: 2.060,
        26: 2.056,
        27: 2.052,
        28: 2.048,
        29: 2.045,
        30: 2.042,
      };
      critical = t95[df] ??
          (df <= 40
              ? 2.021
              : df <= 60
                  ? 2.000
                  : df <= 120
                      ? 1.980
                      : 1.960);
    }
    return {
      'x': nomeX,
      'y': nomeY,
      'n': n,
      'covariancia_amostral': cov,
      'correlacao_pearson': r,
      'reta_regressao': b == null ? null : {'intercepto': a, 'inclinacao': b},
      'r_quadrado': r == null ? null : r * r,
      'teste_t': t == null
          ? null
          : {
              't': t,
              'graus_de_liberdade': n - 2,
              'significativa_5_percento': t.abs() > critical!,
            },
    };
  }

  Map<String, dynamic> _resumoValores(String campo) {
    final valores = _periodosOperacao
        .map((p) => p[campo])
        .whereType<num>()
        .map((v) => v.toDouble())
        .toList()
      ..sort();
    if (valores.isEmpty) return {'amostras': 0};
    final media = valores.reduce((a, b) => a + b) / valores.length;
    final variancia =
        valores.map((v) => (v - media) * (v - media)).reduce((a, b) => a + b) /
            valores.length;
    final mediana = valores.length.isOdd
        ? valores[valores.length ~/ 2]
        : (valores[valores.length ~/ 2 - 1] + valores[valores.length ~/ 2]) / 2;
    return {
      'amostras': valores.length,
      'media': media,
      'mediana': mediana,
      'desvio_padrao': math.sqrt(variancia),
      'minimo': valores.first,
      'maximo': valores.last
    };
  }

  Map<String, dynamic> _outliers(String campo, String nome) {
    final dados = _periodosOperacao
        .where((p) => p[campo] is num)
        .map((p) => (p['periodo'].toString(), (p[campo] as num).toDouble()))
        .toList()
      ..sort((a, b) => a.$2.compareTo(b.$2));
    if (dados.length < 4)
      return {
        'indicador': nome,
        'limite_inferior': null,
        'limite_superior': null,
        'pontos': <Object>[]
      };
    double mediana(List<double> v) => v.length.isOdd
        ? v[v.length ~/ 2]
        : (v[v.length ~/ 2 - 1] + v[v.length ~/ 2]) / 2;
    final valores = dados.map((p) => p.$2).toList();
    final meio = valores.length ~/ 2;
    final q1 = mediana(valores.take(meio).toList());
    final q3 = mediana(valores.skip((valores.length + 1) ~/ 2).toList());
    final iqr = q3 - q1;
    final inferior = q1 - 1.5 * iqr;
    final superior = q3 + 1.5 * iqr;
    return {
      'indicador': nome,
      'limite_inferior': inferior,
      'limite_superior': superior,
      'pontos': dados
          .where((p) => p.$2 < inferior || p.$2 > superior)
          .map((p) => {'periodo': p.$1, 'valor': p.$2})
          .toList()
    };
  }

  Map<String, dynamic>? _prever(String campo, String nome, int horizonte) {
    final dados = _periodosOperacao
        .where((p) => p[campo] is num)
        .map((p) {
          final data = DateTime.tryParse(p['periodo'].toString());
          if (data == null) return null;
          return (data, (p[campo] as num).toDouble());
        })
        .whereType<(DateTime, double)>()
        .toList()
      ..sort((a, b) => a.$1.compareTo(b.$1));
    if (dados.length < 5) return null;
    final n = dados.length;
    final inicio = dados.first.$1;
    final x =
        dados.map((p) => p.$1.difference(inicio).inDays.toDouble()).toList();
    final mx = x.reduce((a, b) => a + b) / n;
    final my = dados.fold<double>(0, (s, p) => s + p.$2) / n;
    var xx = 0.0, xy = 0.0, sse = 0.0;
    for (var i = 0; i < n; i++) {
      xx += (x[i] - mx) * (x[i] - mx);
      xy += (x[i] - mx) * (dados[i].$2 - my);
    }
    if (xx == 0) return null;
    final slope = xy / xx;
    final intercept = my - slope * mx;

    final somaResidualSemana = <int, double>{};
    final contagemSemana = <int, int>{};
    for (var i = 0; i < n; i++) {
      final diaSemana = dados[i].$1.weekday;
      final residuo = dados[i].$2 - (intercept + slope * x[i]);
      somaResidualSemana.update(diaSemana, (valor) => valor + residuo,
          ifAbsent: () => residuo);
      contagemSemana.update(diaSemana, (valor) => valor + 1, ifAbsent: () => 1);
    }
    final sazonalidade = <int, double>{};
    if (n >= 14) {
      for (final dia in somaResidualSemana.keys) {
        final quantidade = contagemSemana[dia]!;
        sazonalidade[dia] = somaResidualSemana[dia]! /
            quantidade *
            quantidade /
            (quantidade + 2);
      }
      final mediaSazonal = dados.fold<double>(0,
              (total, ponto) => total + (sazonalidade[ponto.$1.weekday] ?? 0)) /
          n;
      sazonalidade.updateAll((dia, valor) => valor - mediaSazonal);
    }

    for (var i = 0; i < n; i++) {
      final previsto =
          intercept + slope * x[i] + (sazonalidade[dados[i].$1.weekday] ?? 0);
      final erro = dados[i].$2 - previsto;
      sse += erro * erro;
    }
    final rmse = math.sqrt(sse / n);
    final previsoes = <Map<String, dynamic>>[];
    for (var passo = 1; passo <= horizonte; passo++) {
      final data = dados.last.$1.add(Duration(days: passo));
      final xFuturo = data.difference(inicio).inDays.toDouble();
      final previsto = math.max(
          0.0, intercept + slope * xFuturo + (sazonalidade[data.weekday] ?? 0));
      previsoes.add({
        'periodo': data.toIso8601String().substring(0, 10),
        'valor': previsto
      });
    }
    return {
      'indicador': nome,
      'n': n,
      'rmse_historico': rmse,
      'sazonalidade_semanal': n >= 14,
      'previsoes': previsoes,
      'historico': dados
          .map((p) => {
                'periodo': p.$1.toIso8601String().substring(0, 10),
                'valor': p.$2
              })
          .toList()
    };
  }

  Map<String, dynamic> _estatisticas() {
    final serie = _serie;
    final op = _periodosOperacao;
    final paresProgramados = op
        .where((p) =>
            p['viagens_programadas'] is num && p['viagens_realizadas'] is num)
        .toList();
    final programadas = paresProgramados.fold<double>(
        0, (s, p) => s + (p['viagens_programadas'] as num).toDouble());
    final realizadas = paresProgramados.fold<double>(
        0, (s, p) => s + (p['viagens_realizadas'] as num).toDouble());
    double? somar(String campo) {
      final valores = op.map((p) => p[campo]).whereType<num>();
      if (valores.isEmpty) return null;
      return valores.fold<double>(0, (s, v) => s + v.toDouble());
    }

    final km = somar('quilometragem_km');
    final totalViagens = somar('viagens_realizadas');
    final passageiros = somar('total_passageiros');
    final pagantes = somar('passageiros_pagantes');
    final valoresRelacao = <Map<String, dynamic>>[
      _relacao('viagens_programadas', 'viagens_realizadas',
          'Viagens programadas', 'Viagens realizadas'),
      _relacao('viagens_realizadas', 'quilometragem_km', 'Viagens realizadas',
          'Quilometragem (km)'),
      _relacao('viagens_realizadas', 'total_passageiros', 'Viagens realizadas',
          'Passageiros'),
      _relacao('total_passageiros', 'total_vendas', 'Passageiros', 'Vendas'),
    ].where((r) => (r['n'] as int) >= 2).toList();
    final variaveis = [
      ('viagens_realizadas', 'Viagens'),
      ('quilometragem_km', 'Km'),
      ('total_passageiros', 'Passageiros'),
    ];
    final matriz = <String, Map<String, double?>>{};
    for (final (campoX, nomeX) in variaveis) {
      if (op.where((p) => p[campoX] is num).length < 2) continue;
      final linha = <String, double?>{};
      for (final (campoY, nomeY) in variaveis) {
        if (op.where((p) => p[campoY] is num).length < 2) continue;
        final pares = _pares(campoX, campoY);
        if (pares.length < 2) {
          linha[nomeY] = null;
          continue;
        }
        final mx = pares.fold<double>(0, (s, p) => s + p.$1) / pares.length;
        final my = pares.fold<double>(0, (s, p) => s + p.$2) / pares.length;
        linha[nomeY] =
            pares.fold<double>(0, (s, p) => s + (p.$1 - mx) * (p.$2 - my)) /
                (pares.length - 1);
      }
      matriz[nomeX] = linha;
    }
    const horizon = 30;
    final previsoes = <Map<String, dynamic>?>[
      _prever('viagens_realizadas', 'Viagens realizadas', horizon),
      _prever('quilometragem_km', 'Quilometragem (km)', horizon),
      _prever('total_passageiros', 'Passageiros', horizon),
    ].whereType<Map<String, dynamic>>().toList();
    final ultimaVariacao = op.length >= 2 &&
            op[op.length - 2]['viagens_realizadas'] is num &&
            op.last['viagens_realizadas'] is num
        ? () {
            final ant = op[op.length - 2]['viagens_realizadas'] as num;
            final atual = op.last['viagens_realizadas'] as num;
            return ant == 0 ? null : (atual - ant) / ant * 100;
          }()
        : null;
    const nomesDias = {
      1: 'segunda-feira',
      2: 'terça-feira',
      3: 'quarta-feira',
      4: 'quinta-feira',
      5: 'sexta-feira',
      6: 'sábado',
      7: 'domingo',
    };
    final mediasViagensPorDia = _mediasPorDiaSemana('viagens_realizadas');
    final mediasPassageirosPorDia = _mediasPorDiaSemana('total_passageiros');
    return {
      'periodo_analisado': serie.isEmpty
          ? null
          : '${serie.first['periodo']} a ${serie.last['periodo']}',
      'periodos_com_operacao': op.length,
      'viagens_realizadas': _resumoValores('viagens_realizadas'),
      'quilometragem_km': _resumoValores('quilometragem_km'),
      'taxa_realizacao_percentual':
          programadas > 0 ? realizadas / programadas * 100 : null,
      'km_por_viagem': totalViagens != null && totalViagens > 0 && km != null
          ? km / totalViagens
          : null,
      'passageiros_por_viagem':
          totalViagens != null && totalViagens > 0 && passageiros != null
              ? passageiros / totalViagens
              : null,
      'participacao_pagantes_percentual':
          passageiros != null && passageiros > 0 && pagantes != null
              ? pagantes / passageiros * 100
              : null,
      'variacao_ultimo_periodo_percentual': ultimaVariacao,
      'medias_por_dia_da_semana': {
        'viagens_realizadas': {
          for (final entry in mediasViagensPorDia.entries)
            nomesDias[entry.key]!: entry.value,
        },
        'passageiros': {
          for (final entry in mediasPassageirosPorDia.entries)
            nomesDias[entry.key]!: entry.value,
        },
      },
      'relacoes': valoresRelacao,
      'matriz_covariancia_amostral': matriz,
      'outliers_viagens': _outliers('viagens_realizadas', 'Viagens realizadas'),
      'outliers_km': _outliers('quilometragem_km', 'Quilometragem (km)'),
      'projecoes_temporais': previsoes,
      'nota_previsao':
          'Estimativas baseadas na tendência histórica e no padrão semanal quando há dados; não consideram clima, eventos ou mudanças operacionais.',
      'totais': _resumo?.indicadores,
    };
  }

  Map<String, dynamic> _estatisticasParaIa() {
    final estatisticas = _estatisticas();
    estatisticas.remove('nota_previsao');
    estatisticas.remove('matriz_covariancia_amostral');

    final previsoes = estatisticas['projecoes_temporais'] as List;
    estatisticas['projecoes_temporais'] = previsoes.map((item) {
      final previsao = Map<String, dynamic>.from(item as Map);
      previsao.remove('historico');
      previsao.remove('rmse_historico');
      previsao['previsoes'] =
          ((previsao['previsoes'] as List?) ?? const []).take(7).toList();
      return previsao;
    }).toList();

    for (final chave in ['outliers_viagens', 'outliers_km']) {
      final dados = Map<String, dynamic>.from(estatisticas[chave] as Map);
      final pontos = (dados['pontos'] as List?) ?? const [];
      dados['quantidade_pontos_atipicos'] = pontos.length;
      dados['pontos'] = pontos.take(8).toList();
      estatisticas[chave] = dados;
    }
    return estatisticas;
  }

  Map<int, double> _mediasPorDiaSemana(String campo) {
    final soma = <int, double>{};
    final contagem = <int, int>{};
    for (final p in _serie) {
      if ((p['dias_operacao'] as num? ?? 0) <= 0) continue;
      if (p[campo] is! num) continue;
      final data = DateTime.tryParse(p['periodo'].toString());
      if (data == null) continue;
      soma.update(data.weekday, (v) => v + (p[campo] as num).toDouble(),
          ifAbsent: () => (p[campo] as num).toDouble());
      contagem.update(data.weekday, (v) => v + 1, ifAbsent: () => 1);
    }
    return {for (final dia in soma.keys) dia: soma[dia]! / contagem[dia]!};
  }

  Future<void> _gerarAnaliseIa() async {
    if (_serie.isEmpty || _gerandoAnalise) return;
    final consulta = ++_consultaAnalise;
    setState(() {
      _gerandoAnalise = true;
      _erroAnaliseIa = null;
    });
    try {
      final resultado = await _service.analisar(_estatisticasParaIa());
      if (mounted && consulta == _consultaAnalise) {
        setState(() => _analiseIa = resultado);
      }
    } on RelatoriosException catch (erro) {
      if (mounted && consulta == _consultaAnalise) {
        setState(() => _erroAnaliseIa = erro.mensagem);
      }
    } catch (erro, pilha) {
      debugPrint('Falha ao gerar relatório: $erro\n$pilha');
      if (mounted && consulta == _consultaAnalise) {
        setState(() => _erroAnaliseIa =
            'Não foi possível gerar o relatório agora. Tente novamente.');
      }
    } finally {
      if (mounted && consulta == _consultaAnalise) {
        setState(() => _gerandoAnalise = false);
      }
    }
  }

  Widget _graficoRegressaoLinear() {
    final pares = _pares('viagens_programadas', 'viagens_realizadas')
        .where((p) => p.$1 >= 0 && p.$2 >= 0)
        .toList();
    if (pares.length < 2) {
      return const Card(
          child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                  'Ainda não há períodos suficientes com viagens programadas e realizadas para comparar.')));
    }
    final mediaX = pares.fold<double>(0, (s, p) => s + p.$1) / pares.length;
    final mediaY = pares.fold<double>(0, (s, p) => s + p.$2) / pares.length;
    var xx = 0.0, xy = 0.0;
    for (final p in pares) {
      xx += math.pow(p.$1 - mediaX, 2).toDouble();
      xy += (p.$1 - mediaX) * (p.$2 - mediaY);
    }
    if (xx == 0) return const SizedBox.shrink();
    final inclinacao = xy / xx;
    final inicio =
        pares.map((p) => p.$1).reduce((a, b) => math.min(a, b).toDouble());
    final fim =
        pares.map((p) => p.$1).reduce((a, b) => math.max(a, b).toDouble());
    final pontos = [...pares]..sort((a, b) => a.$1.compareTo(b.$1));
    final minimoY = math
        .min(0.0,
            pares.map((p) => p.$2).reduce((a, b) => math.min(a, b).toDouble()))
        .toDouble();
    final maximoY = pares.map((p) => p.$2).reduce(math.max) * 1.12;
    return Card(
        color: _fundoCard,
        elevation: 0,
        child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Viagens realizadas em relação às programadas',
                    style: TextStyle(
                        color: _azulEscuro, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                const Text(
                    'Cada ponto representa um período; a linha mostra a tendência estimada.',
                    style: TextStyle(color: _cinzaTexto, fontSize: 12)),
                const SizedBox(height: 10),
                Wrap(spacing: 14, children: [
                  _legenda(_azulPrincipal, 'Períodos observados'),
                  _legenda(_cores[2], 'Tendência linear')
                ]),
                const SizedBox(height: 16),
                SizedBox(
                    height: 230,
                    child: LineChart(LineChartData(
                      minX: inicio,
                      maxX: fim == inicio ? inicio + 1 : fim,
                      minY: minimoY,
                      maxY: maximoY == minimoY ? minimoY + 1 : maximoY,
                      lineBarsData: [
                        LineChartBarData(
                            spots: [for (final p in pontos) FlSpot(p.$1, p.$2)],
                            color: Colors.transparent,
                            barWidth: 0,
                            dotData: FlDotData(
                                show: true,
                                getDotPainter: (spot, percent, bar, index) =>
                                    FlDotCirclePainter(
                                        radius: 4,
                                        color: _azulPrincipal,
                                        strokeWidth: 0))),
                        LineChartBarData(
                            spots: [
                              FlSpot(inicio,
                                  mediaY + inclinacao * (inicio - mediaX)),
                              FlSpot(
                                  fim == inicio ? inicio + 1 : fim,
                                  mediaY +
                                      inclinacao *
                                          ((fim == inicio ? inicio + 1 : fim) -
                                              mediaX))
                            ],
                            color: _cores[2],
                            barWidth: 3,
                            dotData: const FlDotData(show: false)),
                      ],
                      lineTouchData: LineTouchData(
                        touchTooltipData: LineTouchTooltipData(
                          getTooltipColor: (_) => Colors.white,
                          tooltipBorderRadius: BorderRadius.circular(8),
                          tooltipBorder:
                              const BorderSide(color: Color(0xFFD7E2EF)),
                          tooltipPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 9),
                          fitInsideHorizontally: true,
                          fitInsideVertically: true,
                          getTooltipItems: (spots) => spots.map((spot) {
                            final rotulo = spot.barIndex == 0
                                ? 'Período observado'
                                : 'Tendência linear';
                            return LineTooltipItem(
                              '$rotulo\nProgramadas: ${_numero(spot.x, casas: 0)}\nRealizadas: ${_numero(spot.y, casas: 0)}',
                              const TextStyle(
                                color: _azulEscuro,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                              textAlign: TextAlign.left,
                            );
                          }).toList(),
                        ),
                      ),
                      titlesData: FlTitlesData(
                        topTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false)),
                        rightTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false)),
                        bottomTitles: AxisTitles(
                          axisNameWidget: const Text('Viagens programadas',
                              style:
                                  TextStyle(fontSize: 10, color: _cinzaTexto)),
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: 30,
                            getTitlesWidget: (x, meta) => SideTitleWidget(
                              meta: meta,
                              child: Text(x.toInt().toString(),
                                  style: const TextStyle(
                                      fontSize: 9, color: _cinzaTexto)),
                            ),
                          ),
                        ),
                        leftTitles: AxisTitles(
                          axisNameWidget: const Text('Realizadas',
                              style:
                                  TextStyle(fontSize: 10, color: _cinzaTexto)),
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: 62,
                            interval: math.max(1.0, (maximoY - minimoY) / 4),
                            getTitlesWidget: (valor, meta) => SideTitleWidget(
                              meta: meta,
                              child: Text(
                                _rotuloEixoY(valor),
                                style: const TextStyle(
                                    fontSize: 9, color: _cinzaTexto),
                              ),
                            ),
                          ),
                        ),
                      ),
                      gridData: const FlGridData(drawVerticalLine: false),
                      borderData: FlBorderData(show: false),
                    ))),
              ],
            )));
  }

  String _numero(num? valor, {int casas = 1}) =>
      valor == null ? 'N/D' : valor.toStringAsFixed(casas);

  String _rotuloEixoY(double valor) {
    final absoluto = valor.abs();
    if (absoluto >= 1000000) {
      return '${(valor / 1000000).toStringAsFixed(1).replaceAll('.', ',')} mi';
    }
    if (absoluto >= 1000) {
      final casas = absoluto >= 10000 ? 0 : 1;
      return '${(valor / 1000).toStringAsFixed(casas).replaceAll('.', ',')} mil';
    }
    return valor.toStringAsFixed(0);
  }

  Widget _secao(String titulo, String descricao, List<Widget> filhos) =>
      Padding(
        padding: const EdgeInsets.only(top: 22),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(titulo,
              style: const TextStyle(
                  color: _azulEscuro,
                  fontSize: 19,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text(descricao,
              style: const TextStyle(color: _cinzaTexto, fontSize: 13)),
          const SizedBox(height: 10),
          ...filhos,
        ]),
      );

  Widget _controlesPrevisao() => Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          DropdownButton<String>(
            value: _campoPrevisao,
            items: const [
              DropdownMenuItem(
                  value: 'viagens_realizadas',
                  child: Text('Viagens realizadas')),
              DropdownMenuItem(
                  value: 'quilometragem_km', child: Text('Quilometragem')),
              DropdownMenuItem(
                  value: 'total_passageiros', child: Text('Passageiros')),
            ],
            onChanged: (valor) {
              if (valor != null) setState(() => _campoPrevisao = valor);
            },
          ),
          for (final dias in [7, 14, 30])
            ChoiceChip(
              label: Text('$dias dias'),
              selected: _horizontePrevisao == dias,
              onSelected: (_) => setState(() => _horizontePrevisao = dias),
            ),
        ],
      );

  String _dataCompleta(String periodo) {
    final data = DateTime.tryParse(periodo);
    if (data == null) return periodo;
    return '${data.day.toString().padLeft(2, '0')}/${data.month.toString().padLeft(2, '0')}/${data.year}';
  }

  Widget _graficoPrevisao() {
    const nomes = {
      'viagens_realizadas': 'Viagens realizadas',
      'quilometragem_km': 'Quilometragem (km)',
      'total_passageiros': 'Passageiros',
    };
    final previsao =
        _prever(_campoPrevisao, nomes[_campoPrevisao]!, _horizontePrevisao);
    if (previsao == null) {
      return const Card(
        color: _fundoCard,
        elevation: 0,
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Text(
              'Ainda precisamos de pelo menos cinco dias com dados para calcular esta projeção.'),
        ),
      );
    }
    final historico =
        (previsao['historico'] as List).cast<Map<String, dynamic>>();
    final futuro = (previsao['previsoes'] as List).cast<Map<String, dynamic>>();
    final inicioExibido = math.max(0, historico.length - 90).toInt();
    final exibido = historico.skip(inicioExibido).toList();
    final dataInicial = DateTime.parse(exibido.first['periodo'].toString());
    final dataFinalHistorico =
        DateTime.parse(exibido.last['periodo'].toString());
    final dataFinalPrevista = DateTime.parse(futuro.last['periodo'].toString());
    double xDaData(String periodo) =>
        DateTime.parse(periodo).difference(dataInicial).inDays.toDouble();
    final pontosHistoricos = [
      for (final ponto in exibido)
        FlSpot(xDaData(ponto['periodo'].toString()),
            (ponto['valor'] as num).toDouble()),
    ];
    final pontosPrevistos = <FlSpot>[
      FlSpot(xDaData(exibido.last['periodo'].toString()),
          (exibido.last['valor'] as num).toDouble()),
      for (final ponto in futuro)
        FlSpot(xDaData(ponto['periodo'].toString()),
            (ponto['valor'] as num).toDouble()),
    ];
    final valoresY = [...pontosHistoricos, ...pontosPrevistos]
        .map((ponto) => ponto.y)
        .toList();
    final minimoDadosY = valoresY.reduce(math.min);
    final maximoDadosY = valoresY.reduce(math.max);
    final faixaDadosY = math.max(1.0, maximoDadosY - minimoDadosY);
    final minimoGraficoY = math.max(0.0, minimoDadosY - faixaDadosY * .08);
    final maximoGraficoY = maximoDadosY + faixaDadosY * .08;
    final intervaloEixoY = math.max(1.0, (maximoGraficoY - minimoGraficoY) / 4);
    final intervaloRotulo =
        math.max(1, dataFinalPrevista.difference(dataInicial).inDays ~/ 6);
    final cor = _cores[_campoPrevisao == 'viagens_realizadas'
        ? 0
        : _campoPrevisao == 'quilometragem_km'
            ? 1
            : 2];
    return Card(
      color: _fundoCard,
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
                'Dados até ${_dataCompleta(dataFinalHistorico.toIso8601String())} · estimativa até ${_dataCompleta(dataFinalPrevista.toIso8601String())}',
                style: const TextStyle(
                    color: _azulEscuro, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Wrap(spacing: 12, children: [
              _legenda(cor, 'Histórico'),
              _legenda(cor.withOpacity(.65), 'Estimativa'),
            ]),
            const SizedBox(height: 6),
            SizedBox(
              height: 260,
              child: LineChart(LineChartData(
                minX: 0,
                maxX:
                    dataFinalPrevista.difference(dataInicial).inDays.toDouble(),
                minY: minimoGraficoY,
                maxY: maximoGraficoY,
                lineBarsData: [
                  LineChartBarData(
                      spots: pontosHistoricos,
                      color: cor,
                      barWidth: 2.5,
                      dotData: const FlDotData(show: false)),
                  LineChartBarData(
                      spots: pontosPrevistos,
                      color: cor.withOpacity(.65),
                      barWidth: 3,
                      dashArray: [7, 4],
                      dotData: const FlDotData(show: true)),
                ],
                lineTouchData: LineTouchData(
                  touchTooltipData: LineTouchTooltipData(
                    getTooltipColor: (_) => Colors.white,
                    tooltipBorderRadius: BorderRadius.circular(8),
                    tooltipBorder: const BorderSide(color: Color(0xFFD7E2EF)),
                    tooltipPadding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    fitInsideHorizontally: true,
                    fitInsideVertically: true,
                    getTooltipItems: (spots) => spots.map((spot) {
                      final data =
                          dataInicial.add(Duration(days: spot.x.round()));
                      final serie =
                          spot.barIndex == 0 ? 'Histórico' : 'Estimativa';
                      return LineTooltipItem(
                        '$serie\n${_dataCompleta(data.toIso8601String())}\n${_numero(spot.y, casas: 0)}',
                        const TextStyle(
                            color: _azulEscuro,
                            fontSize: 12,
                            fontWeight: FontWeight.w600),
                        textAlign: TextAlign.left,
                      );
                    }).toList(),
                  ),
                ),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false)),
                  rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false)),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 36,
                      interval: intervaloRotulo.toDouble(),
                      getTitlesWidget: (x, meta) {
                        final data = dataInicial.add(Duration(days: x.round()));
                        return SideTitleWidget(
                            meta: meta,
                            child: Text(
                                '${data.day.toString().padLeft(2, '0')}/${data.month.toString().padLeft(2, '0')}',
                                style: const TextStyle(
                                    fontSize: 9, color: _cinzaTexto)));
                      },
                    ),
                  ),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 62,
                      interval: intervaloEixoY,
                      getTitlesWidget: (valor, meta) => SideTitleWidget(
                        meta: meta,
                        child: Text(
                          _rotuloEixoY(valor),
                          style:
                              const TextStyle(fontSize: 9, color: _cinzaTexto),
                        ),
                      ),
                    ),
                  ),
                ),
                extraLinesData: ExtraLinesData(
                  verticalLines: [
                    VerticalLine(
                        x: xDaData(exibido.last['periodo'].toString()),
                        color: _cinzaTexto.withOpacity(.65),
                        dashArray: [4, 4],
                        strokeWidth: 1)
                  ],
                ),
                gridData: const FlGridData(drawVerticalLine: false),
                borderData: FlBorderData(show: false),
              )),
            ),
            const SizedBox(height: 8),
            Text(
              (previsao['sazonalidade_semanal'] as bool)
                  ? 'A projeção considera a tendência e a variação típica por dia da semana.'
                  : 'A projeção usa a tendência histórica; ainda não há dados suficientes para estimar o padrão semanal.',
              style: const TextStyle(color: _cinzaTexto, fontSize: 12),
            ),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              _resumoPrevisao('Último dado', exibido.last['periodo'].toString(),
                  exibido.last['valor'] as num, cor),
              _resumoPrevisao(
                  'Fim da estimativa',
                  futuro.last['periodo'].toString(),
                  futuro.last['valor'] as num,
                  cor),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _resumoPrevisao(String titulo, String periodo, num valor, Color cor) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
            color: cor.withOpacity(.08),
            borderRadius: BorderRadius.circular(9)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(titulo,
              style: const TextStyle(color: _cinzaTexto, fontSize: 11)),
          Text('${_dataCompleta(periodo)} · ${_numero(valor, casas: 0)}',
              style: TextStyle(color: cor, fontWeight: FontWeight.bold)),
        ]),
      );
  Widget _legenda(Color cor, String rotulo) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 15, height: 3, color: cor),
        const SizedBox(width: 5),
        Text(rotulo, style: const TextStyle(color: _cinzaTexto, fontSize: 11)),
      ]);

  Widget _painelAnaliseIa() => Card(
        color: const Color(0xFFF0F7FC),
        elevation: 0,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.auto_awesome, color: _azulPrincipal),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Relatório gerencial',
                      style: TextStyle(
                        color: _azulEscuro,
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _gerandoAnalise ? null : _gerarAnaliseIa,
                    icon: _gerandoAnalise
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh),
                    label: Text(_analiseIa == null
                        ? 'Gerar relatório'
                        : 'Gerar novamente'),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                'Gere uma leitura simples dos resultados, tendências e pontos de atenção.',
                style: TextStyle(color: _cinzaTexto, fontSize: 13),
              ),
              if (_gerandoAnalise && _analiseIa == null) ...[
                const SizedBox(height: 16),
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                const Text(
                  'Preparando a conclusão dos relatórios…',
                  style: TextStyle(color: _cinzaTexto),
                ),
              ],
              if (_erroAnaliseIa != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _erroAnaliseIa!,
                    style: const TextStyle(color: Color(0xFFB42318)),
                  ),
                ),
              if (_analiseIa != null)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: SelectableText(
                    _analiseIa!,
                    style: const TextStyle(color: _azulEscuro, height: 1.55),
                  ),
                ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final calc = _resumo == null ? null : _estatisticas();
    return SingleChildScrollView(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 28, 20, 36),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Relatórios e previsões',
                  style: TextStyle(
                    color: _azulEscuro,
                    fontSize: 26,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 5),
                const Text(
                  'Entenda os resultados recentes e acompanhe possíveis cenários para os próximos dias.',
                  style: TextStyle(color: _cinzaTexto),
                ),
                const SizedBox(height: 18),
                if (_carregando)
                  const Padding(
                    padding: EdgeInsets.only(top: 18),
                    child: LinearProgressIndicator(),
                  ),
                if (_erro != null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _erro!,
                            style: const TextStyle(color: Color(0xFFB42318)),
                          ),
                          TextButton(
                            onPressed: _carregarResumo,
                            child: const Text('Tentar novamente'),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (!_carregando &&
                    _erro == null &&
                    _resumo != null &&
                    _resumo!.serie.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(18),
                      child:
                          Text('Ainda não há dados suficientes para análise.'),
                    ),
                  ),
                if (calc != null && _serie.isNotEmpty) ...[
                  _painelAnaliseIa(),
                  const SizedBox(height: 18),
                  _secao(
                    'Relação entre operação programada e realizada',
                    'Compare os períodos registrados e veja a tendência entre viagens previstas e concluídas.',
                    [_graficoRegressaoLinear()],
                  ),
                  _secao(
                    'Série temporal e projeção',
                    'Explore o histórico e escolha o indicador e o horizonte da estimativa.',
                    [
                      _controlesPrevisao(),
                      _graficoPrevisao(),
                      const Card(
                        color: Color(0xFFFFF8E8),
                        child: Padding(
                          padding: EdgeInsets.all(14),
                          child: Text(
                            'As estimativas partem do último dia com dados e podem mudar conforme a operação e o calendário.',
                            style: TextStyle(color: _cinzaTexto),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
