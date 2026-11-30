import 'package:flutter/material.dart';

import 'admin_service.dart';

class AdminPage extends StatefulWidget {
  const AdminPage({super.key, required this.accessToken});

  final String accessToken;

  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  late final AdminService _service;
  List<UsuarioAdministrado> _usuarios = const [];
  List<ArquivoAdministrado> _arquivos = const [];
  bool _carregando = true;
  String? _erro;

  @override
  void initState() {
    super.initState();
    _service = AdminService(accessToken: widget.accessToken);
    _carregar();
  }

  @override
  void dispose() {
    _service.close();
    super.dispose();
  }

  Future<void> _carregar() async {
    setState(() {
      _carregando = true;
      _erro = null;
    });
    try {
      final resultados = await Future.wait([
        _service.listarUsuarios(),
        _service.listarArquivos(),
      ]);
      if (!mounted) return;
      setState(() {
        _usuarios = resultados[0] as List<UsuarioAdministrado>;
        _arquivos = resultados[1] as List<ArquivoAdministrado>;
      });
    } on AdminException catch (erro) {
      if (mounted) setState(() => _erro = erro.mensagem);
    } catch (_) {
      if (mounted) setState(() => _erro = 'Não foi possível carregar a administração.');
    } finally {
      if (mounted) setState(() => _carregando = false);
    }
  }

  Future<void> _abrirFormulario({UsuarioAdministrado? usuario}) async {
    final formulario = GlobalKey<FormState>();
    final nome = TextEditingController(text: usuario?.nome ?? '');
    final email = TextEditingController(text: usuario?.email ?? '');
    final cpf = TextEditingController(text: usuario?.cpf ?? '');
    final celular = TextEditingController(text: usuario?.celular ?? '');
    final senha = TextEditingController();
    var papel = usuario?.papel ?? 'gestor';
    var ativo = usuario?.ativo ?? true;
    var salvando = false;
    String? erro;

    try {
      final salvo = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (contexto, atualizarDialogo) => AlertDialog(
            title: Text(usuario == null ? 'Novo usuário' : 'Editar usuário'),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Form(
                  key: formulario,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextFormField(
                        controller: nome,
                        decoration: const InputDecoration(labelText: 'Nome'),
                        validator: (valor) => valor == null || valor.trim().isEmpty
                            ? 'Informe o nome.'
                            : null,
                      ),
                      TextFormField(
                        controller: email,
                        keyboardType: TextInputType.emailAddress,
                        decoration: const InputDecoration(labelText: 'E-mail'),
                        validator: (valor) => valor == null ||
                                !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                                    .hasMatch(valor.trim())
                            ? 'Informe um e-mail válido.'
                            : null,
                      ),
                      TextFormField(
                        controller: cpf,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'CPF (opcional, apenas números)',
                        ),
                        validator: (valor) => valor != null &&
                                valor.trim().isNotEmpty &&
                                !RegExp(r'^\d{11}$').hasMatch(valor.trim())
                            ? 'O CPF deve ter 11 números.'
                            : null,
                      ),
                      TextFormField(
                        controller: celular,
                        keyboardType: TextInputType.phone,
                        decoration: const InputDecoration(
                          labelText: 'Celular (opcional, DDD + número)',
                        ),
                        validator: (valor) => valor != null &&
                                valor.trim().isNotEmpty &&
                                !RegExp(r'^\d{11}$').hasMatch(valor.trim())
                            ? 'O celular deve ter 11 números.'
                            : null,
                      ),
                      TextFormField(
                        controller: senha,
                        obscureText: true,
                        decoration: InputDecoration(
                          labelText: usuario == null
                              ? 'Senha (mínimo 8 caracteres)'
                              : 'Nova senha (opcional)',
                        ),
                        validator: (valor) {
                          if (usuario == null && (valor?.length ?? 0) < 8) {
                            return 'A senha deve ter pelo menos 8 caracteres.';
                          }
                          if (valor != null &&
                              valor.isNotEmpty &&
                              valor.length < 8) {
                            return 'A senha deve ter pelo menos 8 caracteres.';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        value: papel,
                        decoration: const InputDecoration(labelText: 'Perfil'),
                        items: const [
                          DropdownMenuItem(
                            value: 'gestor',
                            child: Text('Gestor'),
                          ),
                          DropdownMenuItem(
                            value: 'admin',
                            child: Text('Administrador'),
                          ),
                        ],
                        onChanged: salvando
                            ? null
                            : (valor) {
                                if (valor != null) {
                                  atualizarDialogo(() => papel = valor);
                                }
                              },
                      ),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Usuário ativo'),
                        value: ativo,
                        onChanged: salvando
                            ? null
                            : (valor) => atualizarDialogo(() => ativo = valor),
                      ),
                      if (erro != null) ...[
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            erro!,
                            style: TextStyle(
                              color: Theme.of(contexto).colorScheme.error,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: salvando
                    ? null
                    : () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: salvando
                    ? null
                    : () async {
                        if (!formulario.currentState!.validate()) return;
                        final dados = <String, dynamic>{
                          'nome': nome.text.trim(),
                          'email': email.text.trim(),
                          'papel': papel,
                          'ativo': ativo,
                          if (cpf.text.trim().isNotEmpty)
                            'cpf': cpf.text.trim(),
                          if (celular.text.trim().isNotEmpty)
                            'celular': celular.text.trim(),
                          if (usuario != null &&
                              cpf.text.trim().isEmpty &&
                              usuario.cpf != null)
                            'cpf': null,
                          if (usuario != null &&
                              celular.text.trim().isEmpty &&
                              usuario.celular != null)
                            'celular': null,
                          if (senha.text.isNotEmpty) 'senha': senha.text,
                        };
                        atualizarDialogo(() {
                          salvando = true;
                          erro = null;
                        });
                        try {
                          if (usuario == null) {
                            await _service.criarUsuario(dados);
                          } else {
                            await _service.atualizarUsuario(usuario.id, dados);
                          }
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop(true);
                          }
                        } on AdminException catch (falha) {
                          if (!dialogContext.mounted) return;
                          atualizarDialogo(() {
                            salvando = false;
                            erro = falha.mensagem;
                          });
                        } catch (_) {
                          if (!dialogContext.mounted) return;
                          atualizarDialogo(() {
                            salvando = false;
                            erro = 'Não foi possível salvar o usuário.';
                          });
                        }
                      },
                child: salvando
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Salvar'),
              ),
            ],
          ),
        ),
      );
      if (salvo == true && mounted) {
        await _carregar();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(usuario == null
                  ? 'Usuário criado.'
                  : 'Usuário atualizado.'),
            ),
          );
        }
      }
    } finally {
      nome.dispose();
      email.dispose();
      cpf.dispose();
      celular.dispose();
      senha.dispose();
    }
  }

  Future<void> _confirmarExclusaoUsuario(UsuarioAdministrado usuario) async {
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (contexto) => AlertDialog(
        title: const Text('Excluir usuário?'),
        content: Text(
          'A conta de ${usuario.nome} (${usuario.email}) será removida.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(contexto).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.of(contexto).pop(true),
            child: const Text('Excluir usuário'),
          ),
        ],
      ),
    );
    if (confirmar != true) return;
    try {
      await _service.excluirUsuario(usuario.id);
      await _carregar();
    } on AdminException catch (erro) {
      _mensagem(erro.mensagem);
    }
  }

  Future<void> _confirmarExclusaoDados(ArquivoAdministrado arquivo) async {
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (contexto) => AlertDialog(
        title: const Text('Remover dados deste relatório?'),
        content: Text(
          'Serão excluídos ${arquivo.quantidade} registros associados ao '
          'arquivo ${_nomeArquivoExibicao(arquivo.arquivoOrigem)}. '
          'Esta ação não pode ser desfeita.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(contexto).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.of(contexto).pop(true),
            child: const Text('Remover dados'),
          ),
        ],
      ),
    );
    if (confirmar != true) return;
    try {
      final excluidos = await _service.excluirDados(arquivo.arquivoOrigem);
      await _carregar();
      _mensagem('$excluidos registros removidos.');
    } on AdminException catch (erro) {
      _mensagem(erro.mensagem);
    }
  }

  void _mensagem(String texto) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texto)));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Administração',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF173F68),
                      ),
                    ),
                    SizedBox(height: 4),
                    Text('Gerencie contas e dados importados.'),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Atualizar',
                onPressed: _carregando ? null : _carregar,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_erro != null)
            Card(
              child: ListTile(
                leading: const Icon(Icons.error_outline),
                title: Text(_erro!),
                trailing: TextButton(
                  onPressed: _carregar,
                  child: const Text('Tentar novamente'),
                ),
              ),
            ),
          if (_carregando && _usuarios.isEmpty && _arquivos.isEmpty)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _secaoUsuarios(),
                    const SizedBox(height: 16),
                    _secaoDados(),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _secaoUsuarios() {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Usuários',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
                FilledButton.icon(
                  onPressed: () => _abrirFormulario(),
                  icon: const Icon(Icons.person_add_alt_1),
                  label: const Text('Novo usuário'),
                ),
              ],
            ),
            const Divider(height: 24),
            if (_usuarios.isEmpty)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text('Nenhum usuário cadastrado.'),
              )
            else
              ..._usuarios.map(_cartaoUsuario),
          ],
        ),
      ),
    );
  }

  Widget _cartaoUsuario(UsuarioAdministrado usuario) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xFFF6F9FC),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      usuario.nome,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(usuario.email),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 6,
                      children: [
                        _selo(usuario.papel == 'admin' ? 'Administrador' : 'Gestor'),
                        _selo(usuario.ativo ? 'Ativo' : 'Inativo'),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Editar usuário',
                onPressed: () => _abrirFormulario(usuario: usuario),
                icon: const Icon(Icons.edit_outlined),
              ),
              IconButton(
                tooltip: 'Excluir usuário',
                onPressed: () => _confirmarExclusaoUsuario(usuario),
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _secaoDados() {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Dados importados',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            const Text(
              'Confira o período e o tipo de relatório antes de excluir os registros.',
            ),
            const Divider(height: 24),
            if (_arquivos.isEmpty)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text('Nenhum dado importado encontrado.'),
              )
            else
              ..._arquivos.map(_cartaoArquivo),
          ],
        ),
      ),
    );
  }

  Widget _cartaoArquivo(ArquivoAdministrado arquivo) {
    final nomeArquivo = _nomeArquivoExibicao(arquivo.arquivoOrigem);
    final inicio = _formatarData(arquivo.periodoInicial);
    final fim = _formatarData(arquivo.periodoFinal);
    final periodo = arquivo.periodoInicial == null && arquivo.periodoFinal == null
        ? 'Período não informado'
        : '$inicio a $fim';
    final categorias = arquivo.categorias.isEmpty
        ? const ['Tipo de relatório não informado']
        : arquivo.categorias.map(_nomeCategoria).toList();

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xFFF6F9FC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE1EAF3)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: const Color(0xFFE5EFF8),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.insert_drive_file_outlined,
                  color: Color(0xFF173F68),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Tooltip(
                      message: nomeArquivo,
                      child: Text(
                        nomeArquivo,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      children: [
                        _etiquetaDados(
                          Icons.table_rows_outlined,
                          '${arquivo.quantidade} registros',
                        ),
                        _etiquetaDados(Icons.calendar_month_outlined, periodo),
                        ...categorias.map(
                          (categoria) => _etiquetaDados(
                            Icons.folder_open_outlined,
                            categoria,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Remover dados deste arquivo',
                onPressed: () => _confirmarExclusaoDados(arquivo),
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _etiquetaDados(IconData icone, String texto) {
    return Chip(
      avatar: Icon(icone, size: 16, color: const Color(0xFF42627F)),
      label: Text(texto),
      visualDensity: VisualDensity.compact,
      backgroundColor: Colors.white,
      side: const BorderSide(color: Color(0xFFE1EAF3)),
      padding: EdgeInsets.zero,
    );
  }

  String _nomeArquivoExibicao(String caminho) {
    final partes = caminho
        .replaceAll('\\', '/')
        .split('/')
        .where((parte) => parte.isNotEmpty)
        .toList();
    return partes.isEmpty ? caminho : partes.last;
  }

  String _formatarData(String? valor) {
    final texto = valor?.trim() ?? '';
    if (texto.isEmpty) return '—';

    final data = RegExp(r'^(\d{4})-(\d{2})(?:-(\d{2}))?')
        .firstMatch(texto);
    if (data == null) return texto;

    final ano = data.group(1)!;
    final mes = data.group(2)!;
    final dia = data.group(3);
    return dia == null ? '$mes/$ano' : '$dia/$mes/$ano';
  }

  String _nomeCategoria(String categoria) {
    const nomes = {
      'fcv': 'Cumprimento de viagens (FCV)',
      'resumo_fxhr': 'Resumo de horários',
      'fxhr': 'Faixas de horário',
      'linhas': 'Linhas de ônibus',
      'viag_ninic': 'Viagens não iniciadas',
      'viag_nrealiz': 'Viagens não realizadas',
      'viag_nterm': 'Viagens não concluídas',
      'viagens': 'Viagens',
      'passageiros': 'Passageiros',
      'saldos': 'Saldos',
      'resumo_geral': 'Resumo geral',
      'padrao': 'Outros relatórios',
    };
    final nome = nomes[categoria.toLowerCase()];
    if (nome != null) return nome;

    return categoria
        .replaceAll('_', ' ')
        .split(' ')
        .map((parte) => parte.isEmpty
            ? parte
            : '${parte[0].toUpperCase()}${parte.substring(1)}')
        .join(' ');
  }

  Widget _selo(String texto) {
    return Chip(
      visualDensity: VisualDensity.compact,
      label: Text(texto),
      padding: EdgeInsets.zero,
    );
  }
}
