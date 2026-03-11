"""Hierarchical retriever rerank integration tests."""

import pytest

from openviking.retrieve.hierarchical_retriever import HierarchicalRetriever, RetrieverMode
from openviking.server.identity import RequestContext, Role
from openviking_cli.session.user_id import UserIdentifier
from openviking_cli.retrieve.types import ContextType, TypedQuery
from openviking_cli.utils.config import RerankConfig


class DummyStorage:
    def __init__(self) -> None:
        self.collection_name = "context"
        self.global_calls = 0
        self.child_calls = []

    async def collection_exists_bound(self) -> bool:
        return True

    async def search_global_roots_in_tenant(
        self,
        ctx,
        query_vector=None,
        sparse_query_vector=None,
        context_type=None,
        target_directories=None,
        extra_filter=None,
        limit: int = 10,
    ):
        self.global_calls += 1
        return [
            {
                "uri": "viking://resources/a",
                "_score": 0.2,
                "abstract": "doc-a",
                "context_type": "resource",
                "level": 1,
            },
            {
                "uri": "viking://resources/b",
                "_score": 0.1,
                "abstract": "doc-b",
                "context_type": "resource",
                "level": 1,
            },
            {
                "uri": "viking://resources/c",
                "_score": 0.05,
                "context_type": "resource",
                "level": 1,
            },
        ][:limit]

    async def search_children_in_tenant(
        self,
        ctx,
        parent_uri: str,
        query_vector=None,
        sparse_query_vector=None,
        context_type=None,
        target_directories=None,
        extra_filter=None,
        limit: int = 10,
    ):
        self.child_calls.append(parent_uri)
        if parent_uri.endswith("/b") or parent_uri.endswith("resources/b"):
            return [
                {
                    "uri": "viking://resources/b/file1",
                    "_score": 0.99,
                    "abstract": "child-b-1",
                    "context_type": "resource",
                    "level": 2,
                }
            ]
        if parent_uri.endswith("/a") or parent_uri.endswith("resources/a"):
            return [
                {
                    "uri": "viking://resources/a/file1",
                    "_score": 0.99,
                    "abstract": "child-a-1",
                    "context_type": "resource",
                    "level": 2,
                }
            ]
        return []


class DummyRerankClient:
    def __init__(self) -> None:
        self.calls = []

    def rerank_batch(self, query: str, documents: list[str]) -> list[float]:
        self.calls.append((query, list(documents)))
        scores = []
        for doc in documents:
            if doc == "doc-b":
                scores.append(0.9)
            elif doc == "doc-a":
                scores.append(0.1)
            else:
                scores.append(0.0)
        return scores


@pytest.mark.asyncio
async def test_rerank_used_in_thinking_mode(monkeypatch):
    storage = DummyStorage()
    dummy_client = DummyRerankClient()

    def _fake_from_config(_config):
        return dummy_client

    monkeypatch.setattr(
        "openviking.retrieve.hierarchical_retriever.RerankClient.from_config",
        _fake_from_config,
    )

    rerank_cfg = RerankConfig(ak="ak", sk="sk", host="models.bytedance.net:8002", threshold=0.0)
    retriever = HierarchicalRetriever(storage=storage, embedder=None, rerank_config=rerank_cfg)
    ctx = RequestContext(user=UserIdentifier("acc1", "user1", "agent1"), role=Role.USER)

    query = TypedQuery(
        query="q",
        context_type=ContextType.RESOURCE,
        intent="",
        target_directories=["viking://resources/"],
    )

    result = await retriever.retrieve(query, ctx=ctx, limit=2, mode=RetrieverMode.THINKING)

    assert storage.global_calls == 1
    assert dummy_client.calls
    assert any(call_docs == ["doc-a", "doc-b", ""] for _, call_docs in dummy_client.calls)
    assert result.matched_contexts
    assert result.matched_contexts[0].uri.startswith("viking://resources/b/")


@pytest.mark.asyncio
async def test_rerank_not_used_in_quick_mode(monkeypatch):
    storage = DummyStorage()
    dummy_client = DummyRerankClient()

    def _fake_from_config(_config):
        return dummy_client

    monkeypatch.setattr(
        "openviking.retrieve.hierarchical_retriever.RerankClient.from_config",
        _fake_from_config,
    )

    rerank_cfg = RerankConfig(ak="ak", sk="sk", host="models.bytedance.net:8002", threshold=0.0)
    retriever = HierarchicalRetriever(storage=storage, embedder=None, rerank_config=rerank_cfg)
    ctx = RequestContext(user=UserIdentifier("acc1", "user1", "agent1"), role=Role.USER)

    query = TypedQuery(
        query="q",
        context_type=ContextType.RESOURCE,
        intent="",
        target_directories=["viking://resources/"],
    )

    await retriever.retrieve(query, ctx=ctx, limit=2, mode=RetrieverMode.QUICK)

    assert storage.global_calls == 1
    assert dummy_client.calls == []

