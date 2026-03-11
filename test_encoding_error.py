from openai import OpenAI
import os

client = OpenAI(
    api_key="VnCyiIzYAXwNkp1hcQ9isPy8BxwlzDHLqbnNTW2F82WhOXt3djy5A",
    base_url="http://dev1.bytedance.net:8000/v1"
)

try:
    print("Testing with encoding_format='base64'...")
    resp = client.embeddings.create(
        input="test",
        model="bge-m3:latest",
        encoding_format="base64"
    )
    print("Success base64!")
except Exception as e:
    print(f"Failed base64: {e}")

