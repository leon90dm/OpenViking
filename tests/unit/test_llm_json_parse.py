from openviking.models.vlm.llm import parse_json_from_response as parse_vlm_json
from openviking_cli.utils.llm import parse_json_from_response as parse_cli_json


def test_parse_json_repairs_mojibake_strings() -> None:
    response = (
        '{"content":"ç¨æ·æç¡®è¡¨ç¤ºâå¸®æè®°ä½æåæ¬¢ç®æ´åç­â'
        'ï¼è¯´æå¨åç»­å¯¹è¯ä¸­åºä¼åæä¾ç®æ´ãç´æ¥ç'
        'åç­é£æ ¼ï¼åå°ä¸å¿è¦çéºå«åèµè¿°ã"}'
    )
    expected = (
        '用户明确表示“帮我记住我喜欢简洁回答”，说明在后续对话中应优先提供简洁、'
        '直接的回答风格，减少不必要的铺垫和赘述。'
    )

    assert parse_cli_json(response)["content"] == expected
    assert parse_vlm_json(response)["content"] == expected


def test_parse_json_keeps_normal_ascii_unchanged() -> None:
    response = '{"content":"User prefers concise answers."}'

    assert parse_cli_json(response)["content"] == "User prefers concise answers."
    assert parse_vlm_json(response)["content"] == "User prefers concise answers."
