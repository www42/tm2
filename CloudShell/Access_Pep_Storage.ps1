# My IP address [10.1.0.200]
Get-NetIPConfiguration | % IPv4Address | % IPAddress

# Is Private EP reachable by IP address? [Yes]
Test-NetConnection -ComputerName 10.1.0.4 -Port 443

# Is blob accessible by IP address? [No, certificate error]
Invoke-WebRequest -Uri https://10.1.0.4/geheim/Hello.txt -UseBasicParsing | % content

# Name resolution private69118.blob.core.windows.net 
Resolve-DnsName -Name private69118.blob.core.windows.net -Type A
Resolve-DnsName -Name private69118.blob.core.windows.net -Type A -Server 8.8.8.8

# Is blob accessible by DNS name? [Yes]
Invoke-WebRequest -Uri https://private69118.blob.core.windows.net/geheim/Hello.txt -UseBasicParsing | % content
Invoke-WebRequest -Uri https://private69118.privatelink.blob.core.windows.net/geheim/Hello.txt -UseBasicParsing | % content