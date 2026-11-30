import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'auth_service.dart';

class AdminException implements Exception {
  const AdminException(this.mensagem);

  final String mensagem;

  @override
  String toString() => mensagem;
}

class UsuarioAdministrado {
  const UsuarioAdministrado({
    required this.id,
    required this.nome,
    required this.email,
    required this.papel,
    required this.ativo,
    this.cpf,
    this.celular,
  });

  final String id;
  final String nome;
  final String email;
  final String? cpf;
  final String? celular;
  final String papel;
  final bool ativo;

  factory UsuarioAdministrado.fromJson(Map<String, dynamic> json) {
    if (json['id'] is! String ||
        json['nome'] is! String ||
        json['email'] is! String ||
        json['papel'] is! String ||
        json['ativo'] is! bool) {
      throw const FormatException('Usuário inválido');
    }
    return UsuarioAdministrado(
      id: json['id'] as String,
      nome: json['nome'] as String,
      email: json['email'] as String,
      cpf: json['cpf'] as String?,
      celular: json['celular'] as String?,
      papel: json['papel'] as String,
      ativo: json['ativo'] as bool,
    );
  }
}

class ArquivoAdministrado {
  const ArquivoAdministrado({
    required this.arquivoOrigem,
    required this.quantidade,
    required this.categorias,
    this.periodoInicial,
    this.periodoFinal,
  });

  final String arquivoOrigem;
  final int quantidade;
  final List<String> categorias;
  final String? periodoInicial;
  final String? periodoFinal;

  factory ArquivoAdministrado.fromJson(Map<String, dynamic> json) {
    final categorias = json['categorias'];
    if (json['arquivo_origem'] is! String ||
        json['quantidade'] is! int ||
        categorias is! List) {
      throw const FormatException('Arquivo de dados inválido');
    }
    return ArquivoAdministrado(
      arquivoOrigem: json['arquivo_origem'] as String,
      quantidade: json['quantidade'] as int,
      categorias: categorias.cast<String>(),
      periodoInicial: json['periodo_inicial'] as String?,
      periodoFinal: json['periodo_final'] as String?,
    );
  }
}

class AdminService {
  AdminService({http.Client? client, String? baseUrl, required String accessToken})
      : _client = client ?? http.Client(),
        _baseUrl = baseUrl ?? ApiConfig.baseUrl,
        _accessToken = accessToken;

  final http.Client _client;
  final String _baseUrl;
  final String _accessToken;

  void close() => _client.close();

  Future<List<UsuarioAdministrado>> listarUsuarios() async {
    final resposta = await _request('GET', '/admin/usuarios');
    if (resposta is! List) {
      throw const AdminException('Resposta inválida ao listar usuários.');
    }
    try {
      return resposta
          .map((item) => UsuarioAdministrado.fromJson(
              Map<String, dynamic>.from(item as Map)))
          .toList();
    } on Object {
      throw const AdminException('Resposta inválida ao listar usuários.');
    }
  }

  Future<List<ArquivoAdministrado>> listarArquivos() async {
    final resposta = await _request('GET', '/admin/dados/arquivos');
    if (resposta is! List) {
      throw const AdminException('Resposta inválida ao listar os dados.');
    }
    try {
      return resposta
          .map((item) => ArquivoAdministrado.fromJson(
              Map<String, dynamic>.from(item as Map)))
          .toList();
    } on Object {
      throw const AdminException('Resposta inválida ao listar os dados.');
    }
  }

  Future<void> criarUsuario(Map<String, dynamic> dados) async {
    await _request('POST', '/admin/usuarios', corpo: dados);
  }

  Future<void> atualizarUsuario(
      String id, Map<String, dynamic> dados) async {
    await _request('PATCH', '/admin/usuarios/$id', corpo: dados);
  }

  Future<void> excluirUsuario(String id) async {
    await _request('DELETE', '/admin/usuarios/$id');
  }

  Future<int> excluirDados(String arquivoOrigem) async {
    final resposta = await _request(
      'DELETE',
      '/admin/dados',
      corpo: {'arquivo_origem': arquivoOrigem},
    );
    if (resposta is! Map || resposta['quantidade_excluida'] is! int) {
      throw const AdminException('Resposta inválida ao excluir os dados.');
    }
    return resposta['quantidade_excluida'] as int;
  }

  Future<dynamic> _request(
    String metodo,
    String caminho, {
    Map<String, dynamic>? corpo,
  }) async {
    late http.Response resposta;
    final uri = Uri.parse('$_baseUrl$caminho');
    final cabecalhos = <String, String>{
      'Authorization': 'Bearer $_accessToken',
      if (corpo != null) 'Content-Type': 'application/json',
    };
    try {
      switch (metodo) {
        case 'GET':
          resposta = await _client.get(uri, headers: cabecalhos).timeout(
                const Duration(seconds: 20),
              );
          break;
        case 'POST':
          resposta = await _client
              .post(uri, headers: cabecalhos, body: jsonEncode(corpo))
              .timeout(const Duration(seconds: 20));
          break;
        case 'PATCH':
          resposta = await _client
              .patch(uri, headers: cabecalhos, body: jsonEncode(corpo))
              .timeout(const Duration(seconds: 20));
          break;
        case 'DELETE':
          resposta = await _client
              .delete(
                uri,
                headers: cabecalhos,
                body: corpo == null ? null : jsonEncode(corpo),
              )
              .timeout(const Duration(seconds: 20));
          break;
        default:
          throw const AdminException('Operação administrativa inválida.');
      }
    } on AdminException {
      rethrow;
    } on TimeoutException {
      throw const AdminException('O servidor demorou para responder.');
    } on http.ClientException {
      throw const AdminException('Não foi possível conectar ao servidor.');
    }

    dynamic dadosResposta;
    if (resposta.bodyBytes.isNotEmpty) {
      try {
        dadosResposta = jsonDecode(utf8.decode(resposta.bodyBytes));
      } on FormatException {
        throw const AdminException('Resposta inválida do servidor.');
      }
    }
    if (resposta.statusCode < 200 || resposta.statusCode >= 300) {
      final detalhe = dadosResposta is Map ? dadosResposta['detail'] : null;
      if (detalhe is String && detalhe.isNotEmpty) {
        throw AdminException(detalhe);
      }
      throw const AdminException('Não foi possível concluir a operação.');
    }
    return dadosResposta;
  }
}
