from openai import OpenAI
import os

client = OpenAI(
    api_key="VnCyiIzYAXwNkp1hcQ9isPy8BxwlzDHLqbnNTW2F82WhOXt3djy5A",
    base_url="http://dev1.bytedance.net:8000/v1"
)

try:
    print("Testing with default parameters...")
    resp = client.embeddings.create(
        input="test",
        model="bge-m3:latest"
    )
    print("Success default!")
except Exception as e:
    print(f"Failed default: {e}")

try:
    print("\nTesting with encoding_format='float'...")
    resp = client.embeddings.create(
        input="test",
        model="bge-m3:latest",
        encoding_format="float"
    )
    print("Success float!")
except Exception as e:
    print(f"Failed float: {e}")

try:
    print("\nTesting with dimensions=1024...")
    resp = client.embeddings.create(
        input="test",
        model="bge-m3:latest",
        dimensions=1024
    )
    print("Success dimensions!")
except Exception as e:
    print(f"Failed dimensions: {e}")

