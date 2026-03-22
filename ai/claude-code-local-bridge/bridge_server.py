#!/usr/bin/env python3
"""Anthropic Messages API -> OpenAI Chat Completions bridge for local vLLM."""

from __future__ import annotations

import json
import os
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, List, Optional, Union

import httpx
from dotenv import load_dotenv
from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import JSONResponse, StreamingResponse
from pydantic import BaseModel, ConfigDict, Field, ValidationError

load_dotenv()

PROJECT_DIR = Path(__file__).resolve().parent
LOG_DIR = PROJECT_DIR / "logs"
LOG_DIR.mkdir(parents=True, exist_ok=True)

VLLM_BASE_URL = os.getenv("VLLM_BASE_URL", "http://127.0.0.1:18003/v1").rstrip("/")
VLLM_MODEL = os.getenv("VLLM_MODEL", "nvidia/NVIDIA-Nemotron-3-Super-120B-A12B-NVFP4")
HTTP_TIMEOUT_SECONDS = float(os.getenv("BRIDGE_HTTP_TIMEOUT_SECONDS", "180"))
VLLM_MAX_MODEL_LEN = int(os.getenv("VLLM_MAX_MODEL_LEN", "8192"))
BRIDGE_MAX_OUTPUT_TOKENS = int(os.getenv("BRIDGE_MAX_OUTPUT_TOKENS", "2048"))
BRIDGE_CONTEXT_SAFETY_MARGIN = int(os.getenv("BRIDGE_CONTEXT_SAFETY_MARGIN", "256"))
BRIDGE_FORCE_DISABLE_TOOLS = os.getenv("BRIDGE_FORCE_DISABLE_TOOLS", "0").strip().lower() in {
    "1",
    "true",
    "yes",
    "on",
}

app = FastAPI(title="Claude Code Local Bridge", version="0.1.0")


class AnthropicMessage(BaseModel):
    model_config = ConfigDict(extra="allow")

    role: str
    content: Union[str, List[Any]]


class AnthropicTool(BaseModel):
    model_config = ConfigDict(extra="allow")

    name: str
    description: Optional[str] = None
    input_schema: Dict[str, Any] = Field(default_factory=lambda: {"type": "object", "properties": {}})


class AnthropicRequest(BaseModel):
    model_config = ConfigDict(extra="allow")

    model: str
    max_tokens: int = Field(gt=0)
    messages: List[AnthropicMessage]
    system: Optional[Union[str, List[Any]]] = None
    temperature: Optional[float] = None
    top_p: Optional[float] = None
    stop_sequences: Optional[List[str]] = None
    stream: bool = False
    tools: Optional[List[AnthropicTool]] = None
    tool_choice: Optional[Any] = None


class MappingError(Exception):
    pass


def _ts() -> str:
    return datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S-%f")


def _log_json(kind: str, payload: Dict[str, Any]) -> None:
    path = LOG_DIR / f"{_ts()}-{kind}.json"
    with path.open("w", encoding="utf-8") as f:
        json.dump(payload, f, ensure_ascii=False, indent=2)


def _to_text(value: Any) -> str:
    if value is None:
        return ""
    if isinstance(value, str):
        return value
    if isinstance(value, list):
        chunks: List[str] = []
        for item in value:
            if isinstance(item, dict) and item.get("type") == "text":
                chunks.append(str(item.get("text", "")))
            else:
                chunks.append(json.dumps(item, ensure_ascii=False))
        return "\n".join(chunks)
    if isinstance(value, dict):
        return json.dumps(value, ensure_ascii=False)
    return str(value)


def _extract_system(system: Optional[Union[str, List[Any]]]) -> str:
    if system is None:
        return ""
    if isinstance(system, str):
        return system
    if isinstance(system, list):
        parts: List[str] = []
        for block in system:
            if isinstance(block, dict) and block.get("type") == "text":
                parts.append(str(block.get("text", "")))
            else:
                parts.append(_to_text(block))
        return "\n".join(p for p in parts if p)
    return _to_text(system)


def _map_tools(tools: Optional[List[AnthropicTool]]) -> Optional[List[Dict[str, Any]]]:
    if not tools:
        return None

    mapped: List[Dict[str, Any]] = []
    for tool in tools:
        if not tool.name:
            raise MappingError("工具定义缺少 name 字段")
        params = tool.input_schema or {"type": "object", "properties": {}}
        if not isinstance(params, dict):
            raise MappingError(f"工具 {tool.name} 的 input_schema 不是 JSON 对象")
        mapped.append(
            {
                "type": "function",
                "function": {
                    "name": tool.name,
                    "description": tool.description or "",
                    "parameters": params,
                },
            }
        )
    return mapped


def _map_tool_choice(tool_choice: Any) -> Any:
    if tool_choice is None:
        return None

    if isinstance(tool_choice, str):
        if tool_choice in {"auto", "none"}:
            return tool_choice
        if tool_choice == "any":
            return "required"
        raise MappingError(f"不支持的 tool_choice 字符串值: {tool_choice}")

    if isinstance(tool_choice, dict):
        kind = tool_choice.get("type")
        if kind == "auto":
            return "auto"
        if kind == "any":
            return "required"
        if kind == "none":
            return "none"
        if kind == "tool":
            name = tool_choice.get("name")
            if not name:
                raise MappingError("tool_choice.type=tool 时必须提供 name")
            return {"type": "function", "function": {"name": name}}
        raise MappingError(f"不支持的 tool_choice.type: {kind}")

    raise MappingError("tool_choice 类型无效，必须是字符串或对象")


def _anthropic_to_openai_messages(
    messages: List[AnthropicMessage], system: Optional[Union[str, List[Any]]]
) -> List[Dict[str, Any]]:
    output: List[Dict[str, Any]] = []

    system_text = _extract_system(system)
    if system_text:
        output.append({"role": "system", "content": system_text})

    for i, message in enumerate(messages):
        role = message.role
        content = message.content
        if role not in {"user", "assistant"}:
            raise MappingError(f"messages[{i}].role 仅支持 user/assistant，收到: {role}")

        if isinstance(content, str):
            output.append({"role": role, "content": content})
            continue

        if not isinstance(content, list):
            raise MappingError(f"messages[{i}].content 类型无效，必须是字符串或数组")

        text_parts: List[str] = []
        tool_results: List[Dict[str, Any]] = []
        tool_calls: List[Dict[str, Any]] = []

        for j, block in enumerate(content):
            if not isinstance(block, dict):
                raise MappingError(f"messages[{i}].content[{j}] 不是对象")

            block_type = block.get("type")
            if block_type == "text":
                text_parts.append(str(block.get("text", "")))
            elif block_type == "tool_result":
                tool_call_id = block.get("tool_use_id")
                if not tool_call_id:
                    raise MappingError(
                        f"messages[{i}].content[{j}] 是 tool_result 但缺少 tool_use_id"
                    )
                tool_results.append(
                    {
                        "role": "tool",
                        "tool_call_id": tool_call_id,
                        "content": _to_text(block.get("content")),
                    }
                )
            elif block_type == "tool_use":
                name = block.get("name")
                if not name:
                    raise MappingError(
                        f"messages[{i}].content[{j}] 是 tool_use 但缺少 name"
                    )
                tool_call_id = block.get("id") or f"toolu_{uuid.uuid4().hex[:24]}"
                raw_input = block.get("input", {})
                if not isinstance(raw_input, (dict, list)):
                    raw_input = {"value": raw_input}
                tool_calls.append(
                    {
                        "id": tool_call_id,
                        "type": "function",
                        "function": {
                            "name": name,
                            "arguments": json.dumps(raw_input, ensure_ascii=False),
                        },
                    }
                )
            else:
                raise MappingError(
                    f"messages[{i}].content[{j}] type={block_type} 暂不支持，请先使用文本/工具块"
                )

        if role == "assistant":
            if tool_results:
                raise MappingError(f"messages[{i}] role=assistant 不能包含 tool_result")
            msg: Dict[str, Any] = {"role": "assistant", "content": "\n".join(text_parts)}
            if tool_calls:
                msg["tool_calls"] = tool_calls
            output.append(msg)
        else:
            if tool_calls:
                raise MappingError(f"messages[{i}] role=user 不能包含 tool_use")
            if text_parts or not tool_results:
                output.append({"role": "user", "content": "\n".join(text_parts)})
            output.extend(tool_results)

    return output


def _map_stop_reason(openai_finish_reason: Optional[str]) -> str:
    mapping = {
        "stop": "end_turn",
        "length": "max_tokens",
        "tool_calls": "tool_use",
        "content_filter": "end_turn",
        None: "end_turn",
    }
    return mapping.get(openai_finish_reason, "end_turn")


def _openai_message_to_anthropic_content(openai_message: Dict[str, Any]) -> List[Dict[str, Any]]:
    content_blocks: List[Dict[str, Any]] = []

    text = openai_message.get("content")
    if isinstance(text, str) and text:
        content_blocks.append({"type": "text", "text": text})

    tool_calls = openai_message.get("tool_calls") or []
    for tool_call in tool_calls:
        function = tool_call.get("function", {})
        raw_args = function.get("arguments", "{}")
        try:
            parsed_args = json.loads(raw_args) if isinstance(raw_args, str) else raw_args
        except Exception:
            parsed_args = {"raw_arguments": raw_args}

        content_blocks.append(
            {
                "type": "tool_use",
                "id": tool_call.get("id") or f"toolu_{uuid.uuid4().hex[:24]}",
                "name": function.get("name", "unknown_tool"),
                "input": parsed_args if isinstance(parsed_args, (dict, list)) else {"value": parsed_args},
            }
        )

    if not content_blocks:
        content_blocks.append({"type": "text", "text": ""})

    return content_blocks


def _backend_headers() -> Dict[str, str]:
    headers: Dict[str, str] = {}
    vllm_api_key = os.getenv("VLLM_API_KEY", "").strip()
    if vllm_api_key:
        headers["Authorization"] = f"Bearer {vllm_api_key}"
    return headers


def _backend_hint(backend_body: str) -> Optional[str]:
    normalized = backend_body.replace('\\"', '"')
    if "maximum context length is" in normalized and "Please reduce the length of the input prompt" in normalized:
        return (
            "输入 + 输出总长度超过上下文窗口。bridge 已加入自动裁剪；"
            "如仍报错请降低 BRIDGE_MAX_OUTPUT_TOKENS，或减少输入内容。"
        )
    if "max_tokens=" in normalized and "cannot be greater than max_model_len" in normalized:
        return (
            "请求的 max_tokens 超过了 vLLM 的 max_model_len。bridge 已支持自动裁剪，"
            "如仍报错请把 .env 的 VLLM_MAX_MODEL_LEN 设为后端真实值后重启 bridge。"
        )
    if (
        '"auto" tool choice requires --enable-auto-tool-choice and --tool-call-parser to be set'
        in normalized
    ):
        return (
            "vLLM 未启用自动工具调用。请重启 vLLM 并添加 "
            "--enable-auto-tool-choice --tool-call-parser openai "
            "(或其他合适 parser)。临时绕过可在 bridge .env 里设置 "
            "BRIDGE_FORCE_DISABLE_TOOLS=1。"
        )
    if "tool_choice=\"required\" requires --tool-call-parser" in normalized:
        return (
            "vLLM 尚未启用 tool parser。请在 vLLM 启动参数中添加 --tool-call-parser "
            "(例如 hermes / llama3_json)，或把 tool_choice 改为 auto。"
        )
    return None


def _build_openai_payload(req: AnthropicRequest) -> Dict[str, Any]:
    mapped_messages = _anthropic_to_openai_messages(req.messages, req.system)

    # Heuristic estimation to avoid input+output overflowing vLLM max context.
    approx_prompt_tokens = 0
    for message in mapped_messages:
        approx_prompt_tokens += 8  # per-message overhead
        approx_prompt_tokens += len(_to_text(message.get("content")))

    context_limited_max = max(1, VLLM_MAX_MODEL_LEN - approx_prompt_tokens - BRIDGE_CONTEXT_SAFETY_MARGIN)
    effective_max_tokens = min(req.max_tokens, VLLM_MAX_MODEL_LEN, BRIDGE_MAX_OUTPUT_TOKENS, context_limited_max)

    payload: Dict[str, Any] = {
        "model": VLLM_MODEL or req.model,
        "messages": mapped_messages,
        "max_tokens": effective_max_tokens,
        "stream": req.stream,
    }

    if req.temperature is not None:
        payload["temperature"] = req.temperature
    if req.top_p is not None:
        payload["top_p"] = req.top_p
    if req.stop_sequences:
        payload["stop"] = req.stop_sequences

    if not BRIDGE_FORCE_DISABLE_TOOLS:
        mapped_tools = _map_tools(req.tools)
        if mapped_tools:
            payload["tools"] = mapped_tools

        mapped_tool_choice = _map_tool_choice(req.tool_choice)
        if mapped_tool_choice is not None:
            payload["tool_choice"] = mapped_tool_choice

    return payload


def _sse(event: str, data: Dict[str, Any]) -> str:
    return f"event: {event}\ndata: {json.dumps(data, ensure_ascii=False)}\n\n"


@app.get("/healthz")
async def healthz() -> Dict[str, Any]:
    return {
        "ok": True,
        "bridge": "alive",
        "vllm_base_url": VLLM_BASE_URL,
        "vllm_model": VLLM_MODEL,
    }


@app.post("/v1/messages")
async def messages(request: Request):
    request_id = f"req_{uuid.uuid4().hex[:12]}"

    try:
        raw = await request.json()
    except Exception as exc:
        raise HTTPException(status_code=400, detail={"error": f"请求体不是合法 JSON: {exc}"}) from exc

    _log_json("request", {"request_id": request_id, "body": raw})

    try:
        req = AnthropicRequest.model_validate(raw)
    except ValidationError as exc:
        _log_json("error", {"request_id": request_id, "error": "validation_error", "detail": exc.errors()})
        raise HTTPException(status_code=400, detail={"error": "请求字段校验失败", "detail": exc.errors()}) from exc

    try:
        openai_payload = _build_openai_payload(req)
    except MappingError as exc:
        _log_json(
            "error",
            {
                "request_id": request_id,
                "error": "mapping_error",
                "detail": str(exc),
            },
        )
        raise HTTPException(status_code=422, detail={"error": f"协议映射失败: {exc}"}) from exc

    if not req.stream:
        async with httpx.AsyncClient(timeout=HTTP_TIMEOUT_SECONDS) as client:
            try:
                backend_resp = await client.post(
                    f"{VLLM_BASE_URL}/chat/completions",
                    json=openai_payload,
                    headers=_backend_headers(),
                )
            except Exception as exc:
                _log_json(
                    "error",
                    {
                        "request_id": request_id,
                        "error": "backend_connect_error",
                        "detail": str(exc),
                    },
                )
                raise HTTPException(
                    status_code=502,
                    detail={"error": f"无法连接 vLLM 后端: {exc}", "vllm_base_url": VLLM_BASE_URL},
                ) from exc

        backend_text = backend_resp.text
        if backend_resp.status_code >= 400:
            hint = _backend_hint(backend_text)
            _log_json(
                "error",
                {
                    "request_id": request_id,
                    "error": "backend_http_error",
                    "status_code": backend_resp.status_code,
                    "body": backend_text,
                    "hint": hint,
                },
            )
            raise HTTPException(
                status_code=backend_resp.status_code,
                detail={
                    "error": "vLLM 返回错误",
                    "backend_status": backend_resp.status_code,
                    "backend_body": backend_text,
                    "hint": hint,
                },
            )

        try:
            openai_data = backend_resp.json()
        except Exception as exc:
            raise HTTPException(status_code=502, detail={"error": f"vLLM 返回非 JSON: {exc}"}) from exc

        try:
            choice = (openai_data.get("choices") or [])[0]
            message = choice.get("message") or {}
            usage = openai_data.get("usage") or {}
            anthropic_data = {
                "id": f"msg_{uuid.uuid4().hex[:24]}",
                "type": "message",
                "role": "assistant",
                "model": req.model,
                "content": _openai_message_to_anthropic_content(message),
                "stop_reason": _map_stop_reason(choice.get("finish_reason")),
                "stop_sequence": None,
                "usage": {
                    "input_tokens": usage.get("prompt_tokens", 0),
                    "output_tokens": usage.get("completion_tokens", 0),
                },
            }
        except Exception as exc:
            _log_json(
                "error",
                {
                    "request_id": request_id,
                    "error": "response_mapping_error",
                    "detail": str(exc),
                    "openai_data": openai_data,
                },
            )
            raise HTTPException(status_code=502, detail={"error": f"响应映射失败: {exc}"}) from exc

        _log_json(
            "response",
            {
                "request_id": request_id,
                "openai_payload": openai_payload,
                "openai_response": openai_data,
                "anthropic_response": anthropic_data,
            },
        )
        return JSONResponse(anthropic_data)

    async def stream_generator() -> Any:
        msg_id = f"msg_{uuid.uuid4().hex[:24]}"
        text_index: Optional[int] = None
        next_index = 0
        tool_states: Dict[int, Dict[str, Any]] = {}
        finish_reason: Optional[str] = None
        output_tokens = 0
        stream_summary: Dict[str, Any] = {
            "request_id": request_id,
            "openai_payload": openai_payload,
            "events": [],
        }

        async with httpx.AsyncClient(timeout=HTTP_TIMEOUT_SECONDS) as client:
            try:
                async with client.stream(
                    "POST",
                    f"{VLLM_BASE_URL}/chat/completions",
                    json=openai_payload,
                    headers=_backend_headers(),
                ) as backend_stream:
                    if backend_stream.status_code >= 400:
                        error_body = (await backend_stream.aread()).decode("utf-8", errors="replace")
                        hint = _backend_hint(error_body)
                        data = {
                            "type": "error",
                            "error": {
                                "type": "backend_http_error",
                                "message": f"vLLM 返回 {backend_stream.status_code}",
                                "backend_body": error_body,
                                "hint": hint,
                            },
                        }
                        _log_json("error", {"request_id": request_id, **data})
                        yield _sse("error", data)
                        return

                    yield _sse(
                        "message_start",
                        {
                            "type": "message_start",
                            "message": {
                                "id": msg_id,
                                "type": "message",
                                "role": "assistant",
                                "model": req.model,
                                "content": [],
                                "stop_reason": None,
                                "stop_sequence": None,
                                "usage": {"input_tokens": 0, "output_tokens": 0},
                            },
                        },
                    )

                    async for line in backend_stream.aiter_lines():
                        if not line or not line.startswith("data:"):
                            continue
                        payload = line[len("data:") :].strip()
                        if payload == "[DONE]":
                            break

                        try:
                            chunk = json.loads(payload)
                        except Exception:
                            continue

                        choice = (chunk.get("choices") or [{}])[0]
                        delta = choice.get("delta") or {}
                        finish_reason = choice.get("finish_reason") or finish_reason

                        usage = chunk.get("usage") or {}
                        if isinstance(usage.get("completion_tokens"), int):
                            output_tokens = usage["completion_tokens"]

                        text_piece = delta.get("content")
                        if isinstance(text_piece, str) and text_piece:
                            if text_index is None:
                                text_index = next_index
                                next_index += 1
                                yield _sse(
                                    "content_block_start",
                                    {
                                        "type": "content_block_start",
                                        "index": text_index,
                                        "content_block": {"type": "text", "text": ""},
                                    },
                                )
                            yield _sse(
                                "content_block_delta",
                                {
                                    "type": "content_block_delta",
                                    "index": text_index,
                                    "delta": {"type": "text_delta", "text": text_piece},
                                },
                            )

                        for tool_delta in delta.get("tool_calls") or []:
                            try:
                                tindex = int(tool_delta.get("index", 0))
                            except Exception:
                                tindex = 0

                            state = tool_states.setdefault(
                                tindex,
                                {
                                    "id": f"toolu_{uuid.uuid4().hex[:24]}",
                                    "name": "unknown_tool",
                                    "arguments": "",
                                    "content_index": None,
                                },
                            )

                            if tool_delta.get("id"):
                                state["id"] = tool_delta["id"]
                            function = tool_delta.get("function") or {}
                            if function.get("name"):
                                state["name"] = function["name"]

                            if state["content_index"] is None:
                                state["content_index"] = next_index
                                next_index += 1
                                yield _sse(
                                    "content_block_start",
                                    {
                                        "type": "content_block_start",
                                        "index": state["content_index"],
                                        "content_block": {
                                            "type": "tool_use",
                                            "id": state["id"],
                                            "name": state["name"],
                                            "input": {},
                                        },
                                    },
                                )

                            args_piece = function.get("arguments")
                            if isinstance(args_piece, str) and args_piece:
                                state["arguments"] += args_piece
                                yield _sse(
                                    "content_block_delta",
                                    {
                                        "type": "content_block_delta",
                                        "index": state["content_index"],
                                        "delta": {
                                            "type": "input_json_delta",
                                            "partial_json": args_piece,
                                        },
                                    },
                                )

                    if text_index is None and not tool_states:
                        text_index = 0
                        yield _sse(
                            "content_block_start",
                            {
                                "type": "content_block_start",
                                "index": text_index,
                                "content_block": {"type": "text", "text": ""},
                            },
                        )

                    if text_index is not None:
                        yield _sse(
                            "content_block_stop",
                            {"type": "content_block_stop", "index": text_index},
                        )

                    for _, state in sorted(tool_states.items(), key=lambda item: item[1]["content_index"]):
                        yield _sse(
                            "content_block_stop",
                            {
                                "type": "content_block_stop",
                                "index": state["content_index"],
                            },
                        )

                    yield _sse(
                        "message_delta",
                        {
                            "type": "message_delta",
                            "delta": {
                                "stop_reason": _map_stop_reason(finish_reason),
                                "stop_sequence": None,
                            },
                            "usage": {"output_tokens": output_tokens},
                        },
                    )
                    yield _sse("message_stop", {"type": "message_stop"})

                    stream_summary["finish_reason"] = finish_reason
                    stream_summary["output_tokens"] = output_tokens
                    stream_summary["tool_states"] = tool_states
                    _log_json("response", stream_summary)

            except Exception as exc:
                data = {
                    "type": "error",
                    "error": {
                        "type": "stream_error",
                        "message": str(exc),
                    },
                }
                _log_json("error", {"request_id": request_id, **data})
                yield _sse("error", data)

    return StreamingResponse(stream_generator(), media_type="text/event-stream")
