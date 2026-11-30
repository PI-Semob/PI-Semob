import asyncio
import csv
import io
import json
import logging
import os
import re
import sys
from pathlib import Path
from datetime import date, datetime
from typing import Literal

_CAMINHO_SRC = Path(__file__).resolve().parent
if str(_CAMINHO_SRC) not in sys.path:
    sys.path.insert(0, str(_CAMINHO_SRC))

import pandas as pd
from bs4 import BeautifulSoup
from fastapi import Depends, FastAPI, File, HTTPException, Query, Request, UploadFile, status
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse, StreamingResponse
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pwdlib import PasswordHash
from pwdlib.exceptions import UnknownHashError
from pydantic import BaseModel, Field, field_validator
from bson import ObjectId
from pymongo import ASCENDING
from pymongo.errors import DuplicateKeyError, PyMongoError

from conexao import db
from consultas import (exportar_relatorios_csv, filtros_relatorios, listar_relatorios,
                       opcoes_dashboard, resumo_dashboard, resumo_relatorios)
from importacao import concluir_zip, importar_zip, liberar_zip, reservar_zip
from tokens import criar_token, validar_token

app = FastAPI()

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)

colecao_usuarios = db["usuarios"]
colecao_relatorios_mensais = db["relatorios_mensais"]
colecao_zips_processados = db["zips_processados"]
password_hash = PasswordHash.recommended()
PADRAO_EMAIL = re.compile(r"^[^\s@]+@[^\s@]+\.[^\s@]+$")
TOKEN_SECRET = os.getenv("TOKEN_SECRET")
if not TOKEN_SECRET:
    raise RuntimeError("Configure TOKEN_SECRET no arquivo backend/.env")
ADMIN_EMAIL = os.getenv("ADMIN_EMAIL", "").strip().lower()
ADMIN_PASSWORD = os.getenv("ADMIN_PASSWORD", "")
ADMIN_NAME = os.getenv("ADMIN_NAME", "Administrador SEMOB").strip() or "Administrador SEMOB"
if bool(ADMIN_EMAIL) != bool(ADMIN_PASSWORD):
    raise RuntimeError("Configure ADMIN_EMAIL e ADMIN_PASSWORD juntos no arquivo backend/.env")
if ADMIN_EMAIL and not PADRAO_EMAIL.fullmatch(ADMIN_EMAIL):
    raise RuntimeError("ADMIN_EMAIL deve conter um endereço de e-mail válido")
if ADMIN_PASSWORD and len(ADMIN_PASSWORD) < 8:
    raise RuntimeError("ADMIN_PASSWORD deve ter pelo menos 8 caracteres")

autenticacao_bearer = HTTPBearer(auto_error=False)


@app.on_event("startup")
def preparar_indices_de_consulta():
    try:
        colecao_usuarios.create_index("email", unique=True)
    except (PyMongoError, AttributeError):
        logging.getLogger(__name__).warning("Índice único de e-mail indisponível")

    try:
        colecao_relatorios_mensais.create_index([
            ("arquivo_origem", ASCENDING), ("categoria", ASCENDING),
            ("dados_tratados.linha", ASCENDING),
        ])
        colecao_relatorios_mensais.create_index([
            ("categoria", ASCENDING), ("dados_tratados.data", ASCENDING),
        ])
        colecao_relatorios_mensais.create_index([
            ("categoria", ASCENDING), ("dados_tratados.mes", ASCENDING),
            ("dados_tratados.dia", ASCENDING),
        ])
        colecao_relatorios_mensais.create_index([
            ("categoria", ASCENDING), ("dados_tratados.linha", ASCENDING),
            ("dados_tratados.data", ASCENDING),
        ])
    except PyMongoError:
        logging.getLogger(__name__).warning("Índices de consulta indisponíveis")

    if ADMIN_EMAIL:
        preparar_usuario_administrador()


@app.exception_handler(RequestValidationError)
async def tratar_erro_validacao(request: Request, erro: RequestValidationError):
    return JSONResponse(
        status_code=status.HTTP_400_BAD_REQUEST,
        content={"detail": "Dados inválidos"},
    )


class UsuarioCadastro(BaseModel):
    nome: str = Field(min_length=1, max_length=120)
    cpf: str = Field(pattern=r"^\d{11}$")
    email: str = Field(min_length=3, max_length=254)
    celular: str = Field(pattern=r"^\d{11}$")
    senha: str = Field(min_length=8, max_length=128)

    @field_validator("nome", mode="before")
    @classmethod
    def limpar_nome(cls, valor):
        return valor.strip() if isinstance(valor, str) else valor

    @field_validator("email", mode="before")
    @classmethod
    def normalizar_e_validar_email(cls, valor):
        if not isinstance(valor, str):
            return valor

        email = valor.strip().lower()
        if not PADRAO_EMAIL.fullmatch(email):
            raise ValueError("E-mail inválido")
        return email


class LoginEntrada(BaseModel):
    email: str = Field(min_length=1, max_length=254)
    senha: str = Field(min_length=1, max_length=128)

    @field_validator("email", mode="before")
    @classmethod
    def normalizar_email(cls, valor):
        return valor.strip().lower() if isinstance(valor, str) else valor


class AlterarSenhaEntrada(BaseModel):
    senha_atual: str = Field(min_length=1, max_length=128)
    nova_senha: str = Field(min_length=8, max_length=128)


class AnaliseRelatoriosEntrada(BaseModel):
    estatisticas: dict


def _gerar_analise_ia(estatisticas):
    chave = os.getenv("BARO_API_KEY")
    if not chave:
        logging.getLogger(__name__).error("BARO_API_KEY não configurada para análise de relatórios")
        raise HTTPException(503, "A conclusão automática está indisponível no momento. Tente novamente mais tarde.")
    modelo = os.getenv("BARO_MODEL", "google/gemma-3-27b")
    base_url = os.getenv("BARO_API_BASE_URL", "https://ia.maua.br/api/v1")
    def selecionar(dados, campos):
        if not isinstance(dados, dict):
            return {}
        return {campo: dados[campo] for campo in campos if dados.get(campo) is not None}

    compacto = {
        "periodo": estatisticas.get("periodo_analisado"),
        "dias_com_operacao": estatisticas.get("periodos_com_operacao"),
        "viagens": selecionar(
            estatisticas.get("viagens_realizadas"),
            ("amostras", "media", "mediana", "minimo", "maximo"),
        ),
        "quilometragem_km": selecionar(
            estatisticas.get("quilometragem_km"),
            ("amostras", "media", "mediana", "minimo", "maximo"),
        ),
        "taxa_realizacao_percentual": estatisticas.get("taxa_realizacao_percentual"),
        "km_por_viagem": estatisticas.get("km_por_viagem"),
        "passageiros_por_viagem": estatisticas.get("passageiros_por_viagem"),
        "variacao_ultimo_periodo_percentual": estatisticas.get(
            "variacao_ultimo_periodo_percentual"
        ),
        "medias_por_dia_da_semana": estatisticas.get("medias_por_dia_da_semana"),
        "previsoes": [],
    }
    projecoes = estatisticas.get("projecoes_temporais")
    if isinstance(projecoes, list):
        for previsao in projecoes[:3]:
            if isinstance(previsao, dict):
                pontos = previsao.get("previsoes")
                compacto["previsoes"].append({
                    "indicador": previsao.get("indicador"),
                    "dias_com_dados": previsao.get("n"),
                    "proximos_dias": pontos[:3] if isinstance(pontos, list) else [],
                })
    if isinstance(estatisticas.get("totais"), dict):
        compacto["totais"] = selecionar(
            estatisticas["totais"],
            (
                "viagens_programadas",
                "viagens_realizadas",
                "quilometragem_total",
                "total_passageiros",
                "dias_com_dados",
            ),
        )
    dados_ia = json.dumps(compacto, ensure_ascii=False, separators=(",", ":"))
    instrucoes = (
        "Escreva em português uma conclusão prática de até três parágrafos curtos "
        "sobre os dados de transporte. Cite valores quando úteis, distinga previsões "
        "de fatos observados e não invente causas. Não mencione métodos estatísticos.\n"
        f"Dados: {dados_ia}"
    )
    mensagens = [{"role": "user", "content": instrucoes}]
    try:
        from openai import OpenAI, OpenAIError

        with OpenAI(base_url=base_url, api_key=chave, timeout=45) as cliente:
            resposta = cliente.chat.completions.create(
                model=modelo,
                messages=mensagens,
                temperature=0.2,
                max_tokens=700,
            )
        conclusao = resposta.choices[0].message.content
        if not conclusao:
            raise ValueError("A Barô retornou uma conclusão vazia")
        return conclusao
    except ImportError as erro:
        logging.getLogger(__name__).exception("SDK OpenAI indisponível para análise por IA")
        raise HTTPException(503, "A análise automática está indisponível no momento.") from erro
    except (OpenAIError, TimeoutError, IndexError, ValueError) as erro:
        resposta_http = getattr(erro, "response", None)
        logging.getLogger(__name__).exception(
            "Falha ao consultar serviço de análise por IA (HTTP %s, request_id=%s, corpo=%r, prompt_chars=%d): %s",
            getattr(erro, "status_code", None),
            getattr(erro, "request_id", None),
            getattr(erro, "body", None) or getattr(resposta_http, "text", None),
            len(instrucoes),
            erro,
        )
        raise HTTPException(502, "Não foi possível gerar a análise por IA agora.") from erro


class UsuarioResumo(BaseModel):
    id: str
    nome: str
    email: str
    papel: Literal["admin", "gestor"] = "gestor"
    ativo: bool = True


class UsuarioAdminResumo(UsuarioResumo):
    cpf: str | None = None
    celular: str | None = None


class UsuarioAdminCriacao(BaseModel):
    nome: str = Field(min_length=1, max_length=120)
    cpf: str | None = Field(default=None, pattern=r"^\d{11}$")
    email: str = Field(min_length=3, max_length=254)
    celular: str | None = Field(default=None, pattern=r"^\d{11}$")
    senha: str = Field(min_length=8, max_length=128)
    papel: Literal["admin", "gestor"] = "gestor"
    ativo: bool = True

    @field_validator("nome", mode="before")
    @classmethod
    def limpar_nome(cls, valor):
        return valor.strip() if isinstance(valor, str) else valor

    @field_validator("email", mode="before")
    @classmethod
    def normalizar_e_validar_email(cls, valor):
        if not isinstance(valor, str):
            return valor
        email = valor.strip().lower()
        if not PADRAO_EMAIL.fullmatch(email):
            raise ValueError("E-mail inválido")
        return email


class UsuarioAdminAtualizacao(BaseModel):
    nome: str | None = Field(default=None, min_length=1, max_length=120)
    cpf: str | None = Field(default=None, pattern=r"^\d{11}$")
    email: str | None = Field(default=None, min_length=3, max_length=254)
    celular: str | None = Field(default=None, pattern=r"^\d{11}$")
    senha: str | None = Field(default=None, min_length=8, max_length=128)
    papel: Literal["admin", "gestor"] | None = None
    ativo: bool | None = None

    @field_validator("nome", mode="before")
    @classmethod
    def limpar_nome(cls, valor):
        return valor.strip() if isinstance(valor, str) else valor

    @field_validator("email", mode="before")
    @classmethod
    def normalizar_e_validar_email(cls, valor):
        if valor is None or not isinstance(valor, str):
            return valor
        email = valor.strip().lower()
        if not PADRAO_EMAIL.fullmatch(email):
            raise ValueError("E-mail inválido")
        return email


class ExclusaoDadosEntrada(BaseModel):
    arquivo_origem: str = Field(min_length=1, max_length=500)

    @field_validator("arquivo_origem", mode="before")
    @classmethod
    def limpar_arquivo_origem(cls, valor):
        return valor.strip() if isinstance(valor, str) else valor


class CadastroResposta(BaseModel):
    id: str
    mensagem: str


class LoginResposta(BaseModel):
    mensagem: str
    usuario: UsuarioResumo
    access_token: str
    token_type: Literal["bearer"]


def usuario_autenticado(
    credenciais: HTTPAuthorizationCredentials | None = Depends(autenticacao_bearer),
) -> str:
    usuario_id = (
        validar_token(credenciais.credentials, TOKEN_SECRET)
        if credenciais and credenciais.scheme.lower() == "bearer"
        else None
    )
    if not usuario_id:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Token ausente ou inválido",
            headers={"WWW-Authenticate": "Bearer"},
        )
    try:
        usuario = colecao_usuarios.find_one({"_id": ObjectId(usuario_id)})
    except (TypeError, ValueError):
        usuario = None
    except PyMongoError as erro:
        raise HTTPException(503, "Não foi possível validar a sessão") from erro
    if not usuario or usuario.get("ativo", True) is False:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Sessão inválida ou usuário inativo",
            headers={"WWW-Authenticate": "Bearer"},
        )
    return usuario_id


def administrador_autenticado(
    usuario_id: str = Depends(usuario_autenticado),
):
    try:
        usuario = colecao_usuarios.find_one({"_id": ObjectId(usuario_id)})
    except (TypeError, ValueError):
        usuario = None
    except PyMongoError as erro:
        raise HTTPException(503, "Não foi possível validar o administrador") from erro

    if not usuario or usuario.get("ativo", True) is False:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Sessão inválida ou usuário inativo")
    if usuario.get("papel", "gestor") != "admin":
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Acesso restrito a administradores")
    return usuario


def formatar_usuario(usuario):
    return {
        "id": str(usuario.get("_id", "")),
        "nome": usuario.get("nome", "Sem Nome"),
        "email": usuario.get("email", "Sem Email"),
        "papel": usuario.get("papel", "gestor"),
        "ativo": usuario.get("ativo", True),
    }


def formatar_usuario_admin(usuario):
    return {
        **formatar_usuario(usuario),
        "cpf": usuario.get("cpf"),
        "celular": usuario.get("celular"),
    }


def preparar_usuario_administrador():
    try:
        existente = colecao_usuarios.find_one({"email": ADMIN_EMAIL})
        if existente:
            colecao_usuarios.update_one(
                {"_id": existente["_id"]},
                {"$set": {"papel": "admin", "ativo": True}},
            )
            return

        colecao_usuarios.insert_one({
            "nome": ADMIN_NAME,
            "email": ADMIN_EMAIL,
            "senha_hash": password_hash.hash(ADMIN_PASSWORD),
            "papel": "admin",
            "ativo": True,
        })
    except DuplicateKeyError:
        colecao_usuarios.update_one(
            {"email": ADMIN_EMAIL},
            {"$set": {"papel": "admin", "ativo": True}},
        )
    except PyMongoError as erro:
        logging.getLogger(__name__).error("Não foi possível preparar o admin: %s", erro)
        raise


def obter_usuario_por_id(usuario_id: str):
    try:
        object_id = ObjectId(usuario_id)
    except (TypeError, ValueError) as erro:
        raise HTTPException(404, "Usuário não encontrado") from erro
    try:
        usuario = colecao_usuarios.find_one({"_id": object_id})
    except PyMongoError as erro:
        raise HTTPException(503, "Não foi possível consultar o usuário") from erro
    if not usuario:
        raise HTTPException(404, "Usuário não encontrado")
    return usuario


def proteger_ultimo_administrador(usuario, *, papel=None, ativo=None, excluir=False):
    era_admin_ativo = (
        usuario.get("papel", "gestor") == "admin"
        and usuario.get("ativo", True) is not False
    )
    deixa_de_ser_admin = (
        excluir
        or papel == "gestor"
        or ativo is False
    )
    if not era_admin_ativo or not deixa_de_ser_admin:
        return

    try:
        outros_admins = colecao_usuarios.count_documents({
            "_id": {"$ne": usuario["_id"]},
            "papel": "admin",
            "ativo": {"$ne": False},
        })
    except PyMongoError as erro:
        raise HTTPException(503, "Não foi possível verificar os administradores") from erro
    if outros_admins == 0:
        raise HTTPException(409, "Não é possível remover o último administrador ativo")


def senha_valida(senha: str, hash_salvo: str | None):
    if not hash_salvo:
        return False

    try:
        return password_hash.verify(senha, hash_salvo)
    except (TypeError, UnknownHashError):
        return False


@app.post(
    "/usuarios",
    response_model=CadastroResposta,
    status_code=status.HTTP_201_CREATED,
)
def criar_usuario(usuario: UsuarioCadastro):
    try:
        if colecao_usuarios.find_one({"email": usuario.email}):
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="E-mail já cadastrado",
            )

        dados_usuario = usuario.model_dump(exclude={"senha"})
        dados_usuario["senha_hash"] = password_hash.hash(usuario.senha)
        dados_usuario["papel"] = "gestor"
        dados_usuario["ativo"] = True
        resultado = colecao_usuarios.insert_one(dados_usuario)
    except HTTPException:
        raise
    except DuplicateKeyError as erro:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="E-mail já cadastrado",
        ) from erro
    except PyMongoError as erro:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Não foi possível concluir o cadastro",
        ) from erro

    return {
        "id": str(resultado.inserted_id),
        "mensagem": "Usuário criado com sucesso",
    }


@app.post("/login", response_model=LoginResposta)
def login(credenciais: LoginEntrada):
    try:
        usuario = colecao_usuarios.find_one({"email": credenciais.email})
    except PyMongoError as erro:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Não foi possível realizar o login",
        ) from erro

    if (not usuario or usuario.get("ativo", True) is False or not senha_valida(
        credenciais.senha,
        usuario.get("senha_hash"),
    )):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="E-mail ou senha inválidos",
        )

    return {
        "mensagem": "Login realizado com sucesso",
        "usuario": formatar_usuario(usuario),
        "access_token": criar_token(str(usuario["_id"]), TOKEN_SECRET),
        "token_type": "bearer",
    }


@app.post("/usuarios/alterar-senha")
def alterar_senha(
    dados: AlterarSenhaEntrada,
    usuario_id: str = Depends(usuario_autenticado),
):
    try:
        usuario = colecao_usuarios.find_one({"_id": ObjectId(usuario_id)})
        if not usuario:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Usuário da sessão não foi encontrado.",
            )
        if not senha_valida(dados.senha_atual, usuario.get("senha_hash")):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="A senha atual não confere.",
            )
        colecao_usuarios.update_one(
            {"_id": usuario["_id"]},
            {"$set": {"senha_hash": password_hash.hash(dados.nova_senha)}},
        )
    except HTTPException:
        raise
    except PyMongoError as erro:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Não foi possível alterar a senha.",
        ) from erro

    return {"mensagem": "Senha alterada com sucesso."}


@app.get("/usuarios", response_model=list[UsuarioAdminResumo])
@app.get("/admin/usuarios", response_model=list[UsuarioAdminResumo])
def listar_usuarios(_administrador=Depends(administrador_autenticado)):
    try:
        usuarios = list(colecao_usuarios.find())
    except PyMongoError as erro:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Não foi possível listar os usuários",
        ) from erro

    return [formatar_usuario_admin(usuario) for usuario in usuarios]


@app.post(
    "/admin/usuarios",
    response_model=UsuarioAdminResumo,
    status_code=status.HTTP_201_CREATED,
)
def criar_usuario_admin(
    dados: UsuarioAdminCriacao,
    _administrador=Depends(administrador_autenticado),
):
    documento = dados.model_dump(exclude={"senha"})
    documento["senha_hash"] = password_hash.hash(dados.senha)
    try:
        if colecao_usuarios.find_one({"email": dados.email}):
            raise HTTPException(409, "E-mail já cadastrado")
        resultado = colecao_usuarios.insert_one(documento)
        documento["_id"] = resultado.inserted_id
    except HTTPException:
        raise
    except DuplicateKeyError as erro:
        raise HTTPException(409, "E-mail já cadastrado") from erro
    except PyMongoError as erro:
        raise HTTPException(503, "Não foi possível criar o usuário") from erro
    return formatar_usuario_admin(documento)


@app.patch("/admin/usuarios/{usuario_id}", response_model=UsuarioAdminResumo)
def atualizar_usuario_admin(
    usuario_id: str,
    dados: UsuarioAdminAtualizacao,
    administrador=Depends(administrador_autenticado),
):
    usuario = obter_usuario_por_id(usuario_id)
    atualizacoes = dados.model_dump(exclude_unset=True)
    if not atualizacoes:
        return formatar_usuario_admin(usuario)
    for campo in ("nome", "email", "papel", "ativo"):
        if campo in atualizacoes and atualizacoes[campo] is None:
            raise HTTPException(400, f"O campo {campo} não pode ser vazio")
    if (usuario["_id"] == administrador["_id"]
            and (atualizacoes.get("papel") == "gestor"
                 or atualizacoes.get("ativo") is False)):
        raise HTTPException(409, "Use outra conta administradora para alterar seu próprio perfil")

    proteger_ultimo_administrador(
        usuario,
        papel=atualizacoes.get("papel"),
        ativo=atualizacoes.get("ativo"),
    )

    para_definir = {}
    para_remover = {}
    for campo, valor in atualizacoes.items():
        if campo == "senha":
            if valor is None:
                raise HTTPException(400, "Informe uma senha válida")
            para_definir["senha_hash"] = password_hash.hash(valor)
        elif valor is None:
            para_remover[campo] = ""
        else:
            para_definir[campo] = valor

    operacao = {}
    if para_definir:
        operacao["$set"] = para_definir
    if para_remover:
        operacao["$unset"] = para_remover
    try:
        colecao_usuarios.update_one({"_id": usuario["_id"]}, operacao)
        usuario_atualizado = colecao_usuarios.find_one({"_id": usuario["_id"]})
    except DuplicateKeyError as erro:
        raise HTTPException(409, "E-mail já cadastrado") from erro
    except PyMongoError as erro:
        raise HTTPException(503, "Não foi possível atualizar o usuário") from erro
    if not usuario_atualizado:
        raise HTTPException(404, "Usuário não encontrado")
    return formatar_usuario_admin(usuario_atualizado)


@app.delete("/admin/usuarios/{usuario_id}")
def excluir_usuario_admin(
    usuario_id: str,
    administrador=Depends(administrador_autenticado),
):
    usuario = obter_usuario_por_id(usuario_id)
    if usuario["_id"] == administrador["_id"]:
        raise HTTPException(409, "Não é possível excluir a própria conta administrativa")
    proteger_ultimo_administrador(usuario, excluir=True)
    try:
        resultado = colecao_usuarios.delete_one({"_id": usuario["_id"]})
    except PyMongoError as erro:
        raise HTTPException(503, "Não foi possível excluir o usuário") from erro
    if resultado.deleted_count == 0:
        raise HTTPException(404, "Usuário não encontrado")
    return {"mensagem": "Usuário excluído com sucesso"}


@app.get("/admin/dados/arquivos")
def listar_arquivos_de_dados(_administrador=Depends(administrador_autenticado)):
    pipeline = [
        {"$match": {"arquivo_origem": {"$type": "string", "$ne": ""}}},
        {"$group": {
            "_id": "$arquivo_origem",
            "quantidade": {"$sum": 1},
            "categorias": {"$addToSet": "$categoria"},
            "periodo_inicial": {"$min": {
                "$ifNull": ["$dados_tratados.data", "$dados_tratados.mes"],
            }},
            "periodo_final": {"$max": {
                "$ifNull": ["$dados_tratados.data", "$dados_tratados.mes"],
            }},
        }},
        {"$sort": {"_id": 1}},
    ]
    try:
        arquivos = list(colecao_relatorios_mensais.aggregate(pipeline))
    except PyMongoError as erro:
        raise HTTPException(503, "Não foi possível listar os dados importados") from erro

    def formatar_periodo(valor):
        if isinstance(valor, datetime):
            return valor.date().isoformat()
        if isinstance(valor, date):
            return valor.isoformat()
        return valor if isinstance(valor, str) else None

    return [
        {
            "arquivo_origem": arquivo["_id"],
            "quantidade": arquivo["quantidade"],
            "categorias": sorted(categoria for categoria in arquivo["categorias"]
                                 if isinstance(categoria, str)),
            "periodo_inicial": formatar_periodo(arquivo.get("periodo_inicial")),
            "periodo_final": formatar_periodo(arquivo.get("periodo_final")),
        }
        for arquivo in arquivos
    ]


@app.delete("/admin/dados")
def excluir_dados_de_arquivo(
    dados: ExclusaoDadosEntrada,
    _administrador=Depends(administrador_autenticado),
):
    try:
        resultado = colecao_relatorios_mensais.delete_many({
            "arquivo_origem": dados.arquivo_origem,
        })
    except PyMongoError as erro:
        raise HTTPException(503, "Não foi possível excluir os dados") from erro
    if resultado.deleted_count == 0:
        raise HTTPException(404, "Nenhum dado encontrado para esse arquivo")
    return {
        "mensagem": "Dados excluídos com sucesso",
        "arquivo_origem": dados.arquivo_origem,
        "quantidade_excluida": resultado.deleted_count,
    }


@app.get("/health")
def health():
    try:
        db.command("ping")
    except PyMongoError:
        return JSONResponse(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            content={"status": "indisponivel", "banco": "indisponivel"},
        )
    return {"status": "ok", "banco": "conectado"}


@app.get("/dashboard/opcoes")
def consultar_opcoes_dashboard(
    _usuario_id: str = Depends(usuario_autenticado),
):
    try:
        return opcoes_dashboard(colecao_relatorios_mensais)
    except PyMongoError as erro:
        raise HTTPException(503, "Não foi possível consultar o Dashboard") from erro


@app.get("/dashboard/resumo")
def consultar_resumo_dashboard(
    periodo: str | None = Query(default=None, pattern=r"^\d{4}-(0[1-9]|1[0-2])$"),
    abrangencia: Literal["Mensal", "Quinzenal"] | None = None,
    inicio: date | None = None,
    fim: date | None = None,
    linhas: str | None = None,
    dias: str | None = None,
    hora_inicio: int | None = Query(default=None, ge=0, le=23),
    hora_fim: int | None = Query(default=None, ge=0, le=23),
    _usuario_id: str = Depends(usuario_autenticado),
):
    try:
        if (inicio is None) != (fim is None):
            raise HTTPException(400, "Informe as duas datas do intervalo.")
        if inicio and fim and inicio > fim:
            raise HTTPException(400, "A data inicial deve ser anterior à data final.")
        if (hora_inicio is None) != (hora_fim is None):
            raise HTTPException(400, "Informe o início e o fim da faixa horária.")
        if hora_inicio is not None and hora_inicio > hora_fim:
            raise HTTPException(400, "A hora inicial deve ser anterior à hora final.")
        dias_semana = []
        if dias:
            try:
                dias_semana = sorted({int(dia) for dia in dias.split(",")})
            except ValueError as erro:
                raise HTTPException(400, "Dias da semana inválidos.") from erro
            if any(dia < 1 or dia > 7 for dia in dias_semana):
                raise HTTPException(400, "Dias da semana devem estar entre 1 e 7.")
        linhas_selecionadas = sorted({linha.strip() for linha in (linhas or "").split(",") if linha.strip()})
        intervalo_personalizado = inicio is not None and fim is not None
        if intervalo_personalizado:
            periodo = None
        return resumo_dashboard(
            colecao_relatorios_mensais, periodo, abrangencia,
            inicio=inicio, fim=fim, dias_semana=dias_semana,
            linhas=linhas_selecionadas, hora_inicio=hora_inicio,
            hora_fim=hora_fim,
        )
    except PyMongoError as erro:
        raise HTTPException(503, "Não foi possível consultar o Dashboard") from erro


@app.get("/relatorios/filtros")
def consultar_filtros_relatorios(
    _usuario_id: str = Depends(usuario_autenticado),
):
    try:
        return filtros_relatorios(colecao_relatorios_mensais)
    except PyMongoError as erro:
        raise HTTPException(503, "Não foi possível consultar os relatórios") from erro


@app.get("/relatorios/resumo")
def consultar_resumo_relatorios(
    inicio: date | None = None,
    fim: date | None = None,
    granularidade: Literal["diaria", "semanal", "mensal"] = "diaria",
    linha: str | None = Query(default=None, min_length=1, max_length=50),
    _usuario_id: str = Depends(usuario_autenticado),
):
    if inicio and fim and inicio > fim:
        raise HTTPException(400, "A data inicial deve ser anterior à data final.")
    if (inicio is None) != (fim is None):
        raise HTTPException(400, "Informe as duas datas ou deixe ambas vazias.")
    try:
        return resumo_relatorios(colecao_relatorios_mensais, inicio, fim,
                                 granularidade, linha)
    except PyMongoError as erro:
        raise HTTPException(503, "Não foi possível consolidar os relatórios.") from erro


@app.post("/relatorios/analise-ia")
async def analisar_resumo_relatorios(
    entrada: AnaliseRelatoriosEntrada,
    _usuario_id: str = Depends(usuario_autenticado),
):
    conteudo = json.dumps(entrada.estatisticas, ensure_ascii=False)
    if len(conteudo) > 30000:
        raise HTTPException(413, "Não foi possível resumir os dados deste período.")
    texto = await asyncio.to_thread(_gerar_analise_ia, entrada.estatisticas)
    return {"analise": texto, "modelo": os.getenv("BARO_MODEL", "google/gemma-3-27b")}


@app.get("/relatorios/exportar.csv")
def baixar_relatorios_csv(
    tipo: str | None = Query(default=None, min_length=1, max_length=100),
    periodo: str | None = Query(default=None, pattern=r"^\d{4}-(0[1-9]|1[0-2])$"),
    linha: str | None = Query(default=None, min_length=1, max_length=50),
    abrangencia: Literal["Mensal", "Quinzenal"] | None = None,
    _usuario_id: str = Depends(usuario_autenticado),
):
    try:
        registros = exportar_relatorios_csv(
            colecao_relatorios_mensais, tipo, periodo, linha, abrangencia,
        )
    except PyMongoError as erro:
        raise HTTPException(503, "Não foi possível exportar os relatórios.") from erro

    saida = io.StringIO(newline="")
    escritor = csv.writer(saida)
    escritor.writerow(["arquivo_origem", "categoria", "tabela", "registro",
                       "dados_originais", "dados_tratados"])
    for registro in registros:
        escritor.writerow([
            registro.get("arquivo_origem", ""), registro.get("categoria", ""),
            registro.get("tabela", ""), registro.get("linha", ""),
            json.dumps(registro.get("dados_originais", {}), ensure_ascii=False),
            json.dumps(registro.get("dados_tratados", {}), ensure_ascii=False),
        ])
    conteudo = "\ufeff" + saida.getvalue()
    return StreamingResponse(
        iter([conteudo]), media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": "attachment; filename=relatorios_semob.csv"},
    )


@app.get("/relatorios")
def consultar_relatorios(
    page: int = Query(default=1, ge=1),
    limit: int = Query(default=25, ge=1, le=100),
    tipo: str | None = Query(default=None, min_length=1, max_length=100),
    periodo: str | None = Query(default=None, pattern=r"^\d{4}-(0[1-9]|1[0-2])$"),
    linha: str | None = Query(default=None, min_length=1, max_length=50),
    abrangencia: Literal["Mensal", "Quinzenal"] | None = None,
    _usuario_id: str = Depends(usuario_autenticado),
):
    try:
        return listar_relatorios(
            colecao_relatorios_mensais, page, limit, tipo, periodo, linha,
            abrangencia,
        )
    except PyMongoError as erro:
        raise HTTPException(503, "Não foi possível consultar os relatórios") from erro


def ler_tabelas(arquivo, *, milhares=",", decimal="."):
    if hasattr(arquivo, "read"):
        conteudo_html = arquivo.read()
        if isinstance(conteudo_html, bytes):
            conteudo_html = conteudo_html.decode("cp1252")
    elif isinstance(arquivo, Path) or (isinstance(arquivo, str) and "<" not in arquivo):
        conteudo_html = Path(arquivo).read_bytes().decode("cp1252")
    else:
        conteudo_html = arquivo

    tabelas = pd.read_html(
        io.StringIO(conteudo_html), encoding="cp1252",
        thousands=milhares, decimal=decimal,
    )
    tabelas = [
        tabela
        for tabela in tabelas
        if len(tabela.columns) > 1
        and not str(tabela.columns[0]).startswith("SmartDataSource")
    ]
    if not tabelas:
        return []
    soup = BeautifulSoup(conteudo_html, "html.parser")
    cabecalhos_tabelas = []
    for tabela_html in soup.find_all("table", class_="data"):
        cabecalhos = [celula.get_text(" ", strip=True) for celula in tabela_html.find_all("th")]
        if cabecalhos and not cabecalhos[0].startswith("SmartDataSource"):
            cabecalhos_tabelas.append(cabecalhos)
    for tabela, cabecalhos in zip(tabelas, cabecalhos_tabelas):
        if len(cabecalhos) == len(tabela.columns):
            tabela.columns = cabecalhos
    return tabelas


def ler_tabela(arquivo, *, milhares=",", decimal="."):
    tabelas = ler_tabelas(arquivo, milhares=milhares, decimal=decimal)
    return max(tabelas, key=len) if tabelas else pd.DataFrame()


def normalizar_valor_numerico(valor):
    if pd.isna(valor) or isinstance(valor, (int, float)):
        return valor
    texto = str(valor).strip().replace(" ", "")
    if "," in texto and "." in texto:
        return texto.replace(".", "").replace(",", ".")
    if "," in texto:
        return texto.replace(",", ".")
    return texto


def normalizar_inteiro_com_milhar(valor):
    if isinstance(valor, str):
        texto = valor.strip().replace(" ", "")
        if re.fullmatch(r"[+-]?\d{1,3}(?:\.\d{3})+", texto):
            return texto.replace(".", "")
    return normalizar_valor_numerico(valor)


def padronizar(arquivo, mapeamento, inteiros=(), decimais=(), datas=(),
               inteiros_com_milhar=()):
    tabela = arquivo.copy() if isinstance(arquivo, pd.DataFrame) else ler_tabela(arquivo).copy()
    tabela.columns = [str(coluna).strip() for coluna in tabela.columns]
    tabela = tabela.rename(columns=mapeamento)

    for coluna in inteiros:
        if coluna in tabela.columns:
            normalizar = (normalizar_inteiro_com_milhar
                          if coluna in inteiros_com_milhar
                          else normalizar_valor_numerico)
            valores = tabela[coluna].map(normalizar)
            tabela[coluna] = pd.to_numeric(valores, errors="coerce").fillna(0).astype("int64")

    for coluna in decimais:
        if coluna in tabela.columns:
            valores = tabela[coluna].map(normalizar_valor_numerico)
            tabela[coluna] = pd.to_numeric(valores, errors="coerce").fillna(0.0)

    for coluna in datas:
        if coluna in tabela.columns:
            tabela[coluna] = pd.to_datetime(tabela[coluna], dayfirst=True, errors="coerce")
    return tabela


def tratar_fcv(arquivo):
    return padronizar(arquivo, {
        "Data": "data", 
        "manha_p": "manha_programadas", 
        "manha_r": "manha_realizadas",
        "tarde_p": "tarde_programadas", 
        "tarde_r": "tarde_realizadas",
        "noite_p": "noite_programadas", 
        "noite_r": "noite_realizadas",
        "programadas": "viagens_programadas", 
        "realizadas": "viagens_realizadas",
    }, inteiros=("manha_programadas", "manha_realizadas", "tarde_programadas", "tarde_realizadas", "noite_programadas", "noite_realizadas", "viagens_programadas", "viagens_realizadas"), datas=("data",))


def tratar_resumo_fxhr(arquivo):
    return padronizar(arquivo, {
        "Data": "data", 
        "Fx_Hor": "faixa_horaria", 
        "Nr_Veiculos": "numero_veiculos",
        "Nr_Viagens": "numero_viagens",
    }, inteiros=("numero_veiculos", "numero_viagens"), datas=("data",))


def tratar_fxhr(arquivo):
    return padronizar(arquivo, {
        "Data": "data", 
        "Linha": "linha", 
        "Fx_Hor": "faixa_horaria",
        "Nr_Veiculos": "numero_veiculos", 
        "Nr_Viagens": "numero_viagens", 
        "Partidas": "partidas",
    }, inteiros=("numero_veiculos", "numero_viagens", "partidas"), datas=("data",))


def tratar_linhas(arquivo):
    return padronizar(arquivo, {
        "Data": "data", 
        "Linha": "linha", 
        "kmTotal": "quilometragem_total", 
        "nrViagens": "numero_viagens",
    }, inteiros=("numero_viagens",), decimais=("quilometragem_total",), datas=("data",))


def tratar_viag_ninic(arquivo):
    return padronizar(arquivo, {
        "Data": "data", 
        "Linha": "linha", 
        "Atendimento": "atendimento", 
        "Prefixo": "prefixo",
        "Atividade": "atividade", 
        "Motorista": "motorista", 
        "Sentido": "sentido", 
        "Tabela": "tabela",
        "statusSaida": "status_saida", 
        "statusChegada": "status_chegada",
        "inicioProgramado": "inicio_programado", 
        "inicioRealizado": "inicio_realizado",
        "fimProgramado": "fim_programado", 
        "fimRealizado": "fim_realizado",
        "kmProd": "km_produtivo", 
        "kmImprod": "km_improdutivo", 
        "kmTotal": "km_total",
    }, decimais=("km_produtivo", "km_improdutivo", "km_total"), datas=("data",))


def tratar_viag_nrealiz(arquivo):
    return padronizar(arquivo, {
        "Data": "data", 
        "Linha": "linha", 
        "Atendimento": "atendimento", 
        "Prefixo": "prefixo",
        "Atividade": "atividade", 
        "Motorista": "motorista", 
        "Sentido": "sentido", 
        "Tabela": "tabela",
        "statusSaida": "status_saida", 
        "statusChegada": "status_chegada",
        "inicioProgramado": "inicio_programado", 
        "inicioRealizado": "inicio_realizado",
        "fimProgramado": "fim_programado", 
        "fimRealizado": "fim_realizado",
        "kmProd": "km_produtivo", 
        "kmImprod": "km_improdutivo", 
        "kmTotal": "km_total",
    }, decimais=("km_produtivo", "km_improdutivo", "km_total"), datas=("data",))


def tratar_viag_nterm(arquivo):
    return padronizar(arquivo, {
        "Data": "data", 
        "Linha": "linha", 
        "Atendimento": "atendimento", 
        "Prefixo": "prefixo",
        "Atividade": "atividade", 
        "Motorista": "motorista", 
        "Sentido": "sentido", 
        "Tabela": "tabela",
        "statusSaida": "status_saida", 
        "statusChegada": "status_chegada",
        "inicioProgramado": "inicio_programado", 
        "inicioRealizado": "inicio_realizado",
        "fimProgramado": "fim_programado", 
        "fimRealizado": "fim_realizado",
        "kmProd": "km_produtivo", 
        "kmImprod": "km_improdutivo", 
        "kmTotal": "km_total",
    }, decimais=("km_produtivo", "km_improdutivo", "km_total"), datas=("data",))


def tratar_viagens(arquivo):
    return padronizar(arquivo, {
        "Data": "data", 
        "Linha": "linha", 
        "Prefixo": "prefixo", 
        "Atividade": "atividade",
        "Sentido": "sentido", 
        "Fx_Hor": "faixa_horaria", 
        "inicioRealizado": "inicio_realizado",
        "fimRealizado": "fim_realizado", 
        "kmProd": "km_produtivo",
        "kmImprod": "km_improdutivo", 
        "kmTotal": "km_total",
    }, decimais=("km_produtivo", "km_improdutivo", "km_total"), datas=("data",))


def tratar_passageiros(arquivo):
    tabela = (arquivo if isinstance(arquivo, pd.DataFrame)
              else ler_tabela(arquivo, milhares=".", decimal=","))
    contagens = ("passageiros_catraca", "passageiros_antecipados",
                 "passageiros_nao_pagantes", "total_passageiros")
    return padronizar(tabela, {
        "Mês": "mes", 
        "Dia": "dia", 
        "Catraca": "passageiros_catraca",
        "Antecipados": "passageiros_antecipados", 
        "Não Pagantes": "passageiros_nao_pagantes",
        "Total Passageiros": "total_passageiros",
    }, inteiros=("dia", *contagens), inteiros_com_milhar=contagens)


def tratar_saldos(arquivo):
    if isinstance(arquivo, pd.DataFrame):
        tabela = arquivo
    else:
        tabelas = ler_tabelas(arquivo)
        if not tabelas:
            tabela = pd.DataFrame()
        else:
            tabela = tabelas[0]
            for proxima in tabelas[1:]:
                chaves = [coluna for coluna in ("Mês", "Dia") if coluna in tabela.columns and coluna in proxima.columns]
                tabela = tabela.merge(proxima, on=chaves, how="outer") if chaves else pd.concat([tabela, proxima], ignore_index=True)
    return padronizar(tabela, {
        "Mês": "mes", 
        "Dia": "dia", 
        "Série": "serie",
        "Créditos transferidos para cartões": "creditos_transferidos_cartoes",
        "Créditos transferidospara cartões": "creditos_transferidos_cartoes",
        "Saldo Final": "saldo_final", 
        "Total Vendas": "total_vendas",
        "Total Utilização": "total_utilizacao", 
        "Crédito Circulante": "credito_circulante",
    }, inteiros=("dia",), decimais=("creditos_transferidos_cartoes", "saldo_final", "total_vendas", "total_utilizacao", "credito_circulante"))


def tratar_resumo_geral(arquivo):
    return padronizar(arquivo, {
        "Data": "data", 
        "diaSem": "dia_semana", 
        "nrVeiculos": "numero_veiculos",
        "nrMaxVeicFx": "veiculos_pico_faixa", 
        "nrViagensProgr": "viagens_programadas",
        "nrViagensRealiz": "viagens_realizadas", 
        "Dif Viagens": "diferenca_viagens",
        "kmProd": "km_produtivo", 
        "kmImprod": "km_improdutivo", 
        "kmTotal": "km_total",
    }, inteiros=("numero_veiculos", "veiculos_pico_faixa", "viagens_programadas", "viagens_realizadas", "diferenca_viagens"), decimais=("km_produtivo", "km_improdutivo", "km_total"), datas=("data",))


def tratar_padrao(arquivo):
    return padronizar(arquivo, {
        "Data": "data", 
        "Mês": "mes", 
        "Dia": "dia", 
        "Linha": "linha",
        "Fx_Hor": "faixa_horaria", 
        "Nr_Veiculos": "numero_veiculos",
        "Nr_Viagens": "numero_viagens", 
        "Partidas": "partidas", 
        "kmTotal": "km_total",
        "nrViagens": "numero_viagens", 
        "Catraca": "passageiros_catraca",
        "Antecipados": "passageiros_antecipados", 
        "Não Pagantes": "passageiros_nao_pagantes",
        "Total Passageiros": "total_passageiros",
    }, inteiros=("dia", "numero_veiculos", "numero_viagens", "partidas", "nrViagens", "passageiros_catraca", "passageiros_antecipados", "passageiros_nao_pagantes", "total_passageiros"), decimais=("km_total",), datas=("data",))


def identificar_tratamento(nome_origem):
    if isinstance(nome_origem, str) and "<" in nome_origem:
        nome_origem = ""
    nome = re.sub(r"[^a-z0-9]+", "_", str(nome_origem).lower().replace("\\", "/").split("/")[-1])
    if "fcv" in nome:
        categoria, tratamento = "fcv", tratar_fcv
    elif "resumo_fxhr" in nome or "mensal_resumo" in nome:
        categoria, tratamento = "resumo_fxhr", tratar_resumo_fxhr
    elif "fxhr" in nome:
        categoria, tratamento = "fxhr", tratar_fxhr
    elif "linhas" in nome:
        categoria, tratamento = "linhas", tratar_linhas
    elif "viag_ninic" in nome:
        categoria, tratamento = "viag_ninic", tratar_viag_ninic
    elif "viag_nrealiz" in nome:
        categoria, tratamento = "viag_nrealiz", tratar_viag_nrealiz
    elif "viag_nterm" in nome:
        categoria, tratamento = "viag_nterm", tratar_viag_nterm
    elif "viagens" in nome:
        categoria, tratamento = "viagens", tratar_viagens
    elif "passageiros" in nome:
        categoria, tratamento = "passageiros", tratar_passageiros
    elif "saldos" in nome:
        categoria, tratamento = "saldos", tratar_saldos
    elif re.search(r"(?:mensal|quinzenal)_?\d{6}", nome):
        categoria, tratamento = "resumo_geral", tratar_resumo_geral
    else:
        categoria, tratamento = "padrao", tratar_padrao
    return categoria, tratamento


def rotear_arquivo(arquivo, nome_arquivo=None):
    nome_origem = nome_arquivo or (arquivo if isinstance(arquivo, (str, Path)) else "")
    categoria, tratamento = identificar_tratamento(nome_origem)
    return categoria, tratamento(arquivo)


@app.post("/relatorios/importar-zip")
async def importar_relatorios_zip(file: UploadFile = File(...)):
    id_reserva = await asyncio.to_thread(reservar_zip, file, colecao_zips_processados)
    fila = asyncio.Queue()
    loop = asyncio.get_running_loop()

    def publicar_progresso(mensagem, percentual):
        loop.call_soon_threadsafe(
            fila.put_nowait,
            {"tipo": "progresso", "mensagem": mensagem, "progresso": percentual},
        )

    async def processar():
        try:
            resultado = await asyncio.to_thread(
                importar_zip, file, colecao_relatorios_mensais,
                identificar_tratamento, publicar_progresso,
            )
            await asyncio.to_thread(concluir_zip, colecao_zips_processados, id_reserva)
            return resultado
        except Exception:
            await asyncio.to_thread(liberar_zip, colecao_zips_processados, id_reserva)
            raise

    async def eventos():
        tarefa = asyncio.create_task(processar())
        inicial = {"tipo": "progresso", "mensagem": "Hash do ZIP conferido. Iniciando extração...", "progresso": 10}
        yield f"data: {json.dumps(inicial, ensure_ascii=False)}\n\n"
        while not tarefa.done() or not fila.empty():
            try:
                evento = await asyncio.wait_for(fila.get(), timeout=0.5)
                yield f"data: {json.dumps(evento, ensure_ascii=False)}\n\n"
            except asyncio.TimeoutError:
                continue
        try:
            resultado = tarefa.result()
            evento = {"tipo": "concluido", "mensagem": "Importação concluída.", "progresso": 100, "resultado": resultado}
        except HTTPException as erro:
            detalhe = erro.detail
            mensagem = detalhe if isinstance(detalhe, str) else detalhe.get("mensagem", "Falha ao importar o ZIP.")
            evento = {"tipo": "erro", "mensagem": mensagem}
            if isinstance(detalhe, dict) and "resultado" in detalhe:
                evento["resultado"] = detalhe["resultado"]
        except Exception:
            evento = {"tipo": "erro", "mensagem": "Falha inesperada ao processar o ZIP."}
        yield f"data: {json.dumps(evento, ensure_ascii=False)}\n\n"

    return StreamingResponse(
        eventos(), media_type="text/event-stream",
        headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"},
    )


@app.post("/converter_relatorio_html")
@app.post("/relatorios/upload-mensal")
async def upload_relatorio_html(file: UploadFile = File(...)):
    if not file.filename or not file.filename.lower().endswith((".html", ".htm")):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Envie um arquivo HTML",
        )

    try:
        conteudo_html = (await file.read()).decode("cp1252")
        categoria, dataframe = rotear_arquivo(conteudo_html, file.filename)
        registros = json.loads(
            dataframe.to_json(orient="records", date_format="iso", force_ascii=False)
        )
    except (ValueError, UnicodeDecodeError, pd.errors.ParserError) as erro:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Não foi possível processar o arquivo HTML: {erro}",
        ) from erro

    return {
        "arquivo": file.filename,
        "categoria": categoria,
        "quantidade": len(registros),
        "dados": registros,
    }
