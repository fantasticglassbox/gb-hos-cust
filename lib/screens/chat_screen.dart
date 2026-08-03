import 'package:flutter/material.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'dart:convert';
import 'package:gb_hos_cust/config/app_config.dart';
import 'package:gb_hos_cust/services/storage_service.dart';
import 'package:gb_hos_cust/services/api_service.dart';

class ChatScreen extends StatefulWidget {
  /// Which staff role this thread talks to. 'reception' (front desk) is
  /// always available; 'restaurant' is only available while the guest has
  /// an active order (the backend gates creation either way).
  final String target;

  const ChatScreen({super.key, this.target = 'reception'});

  bool get isRestaurant => target == 'restaurant';

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _controller = TextEditingController();
  final List<Map<String, dynamic>> _messages = [];
  WebSocketChannel? _channel;
  final ScrollController _scrollController = ScrollController();
  String? _roomNumber;
  int? _chatId;
  int? _roomId;
  bool _isConnected = false;
  bool _connectionError = false;
  bool _isConnecting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _initializeChat();
  }

  Future<void> _initializeChat() async {
    setState(() {
      _isConnecting = true;
      _connectionError = false;
      _errorMessage = null;
    });

    try {
      // Load room info - prefer stored room_id from check-in
      var roomId = await StorageService.getRoomId();
      final roomNumber = await StorageService.getRoomNumber();
      
      if (roomId == null && roomNumber != null) {
        // Fallback: try to get room_id from API
        roomId = await ApiService.getRoomIdByNumber(roomNumber);
      }
      
      if (roomId == null) {
        throw Exception('Room not found. Please check in first.');
      }

      // Get or create chat for the requested target (reception/restaurant).
      final chat =
          await ApiService.createOrGetChat(roomId, target: widget.target);

      final chatId = chat['ID'] ?? chat['id'];
      if (chatId == null) {
        throw Exception('Failed to get chat ID');
      }

      setState(() {
        _roomNumber = roomNumber;
        _roomId = roomId;
        _chatId = chatId is int ? chatId : int.tryParse(chatId.toString());
      });

      // Load existing messages
      await _loadMessages();

      // Now connect to websocket
      await _connectWebSocket();
    } catch (e) {
      setState(() {
        _isConnecting = false;
        _connectionError = true;
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _loadMessages() async {
    if (_chatId == null) return;

    try {
      final messages = await ApiService.getChatMessages(_chatId!);
      setState(() {
        _messages.clear();
        for (final msg in messages) {
          // Try multiple timestamp field names and formats
          DateTime? timestamp;
          final timestampStr = msg['CreatedAt'] ?? 
                              msg['created_at'] ?? 
                              msg['createdAt'] ?? 
                              msg['timestamp'] ?? 
                              '';
          
          if (timestampStr != null && timestampStr.toString().isNotEmpty) {
            // Try parsing the timestamp string
            timestamp = DateTime.tryParse(timestampStr.toString());
            
            // If parsing failed, try to handle common formats
            if (timestamp == null) {
              // Try parsing as milliseconds since epoch
              final ms = int.tryParse(timestampStr.toString());
              if (ms != null) {
                timestamp = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
              }
            }
            
            // Convert UTC timestamp to local time for display
            if (timestamp != null) {
              // If timestamp string ends with 'Z' or is marked as UTC, convert to local
              if (timestampStr.toString().endsWith('Z') || timestamp.isUtc) {
                timestamp = timestamp.toLocal();
              }
            }
          }
          
          // Use current time as fallback, but log the issue
          if (timestamp == null) {
            debugPrint('Warning: Could not parse timestamp from message: $msg');
            timestamp = DateTime.now();
          }
          
          // Preserve the three sender categories from the server: receptionist
          // (staff reply, shown left), system (server-authored notices like
          // "Order #N received"), everything else is the guest themselves.
          final rawSender = msg['sender'];
          final localSender = rawSender == 'receptionist'
              ? 'reception'
              : rawSender == 'system'
                  ? 'system'
                  : 'me';
          _messages.add({
            'text': msg['content'] ?? '',
            'sender': localSender,
            'timestamp': timestamp,
          });
        }
      });
      _scrollToBottom();
    } catch (e) {
      print('Error loading messages: $e');
    }
  }

  Future<void> _connectWebSocket() async {
    // Close any previous channel before opening a new one so retries don't
    // stack listeners (each lingering listener would deliver the same echo
    // again, producing duplicate bubbles).
    try {
      await _channel?.sink.close();
    } catch (_) {/* ignore */}
    _channel = null;

    if (_chatId == null || _roomId == null) {
      setState(() {
        _connectionError = true;
        _errorMessage = 'Missing chat ID or room ID';
        _isConnecting = false;
      });
      return;
    }

    try {
      final token = await StorageService.getToken();
      if (token == null) {
        throw Exception('Authentication required');
      }

      // Use the configured WebSocket URL and append query parameters
      final baseWsUrl = AppConfig.instance.wsUrl.trim();

      // Build query parameters
      final queryParams = {
        'chat_id': _chatId.toString(),
        'room_id': _roomId.toString(),
        'token': token,
      };

      // Parse the base URL and add query parameters
      final uri = Uri.parse(baseWsUrl);
      final wsUrl = uri.replace(queryParameters: {
        ...uri.queryParameters,
        ...queryParams,
      });

      // Debug: print the constructed URL
      print('Connecting to WebSocket: ${wsUrl.toString()}');

      _channel = WebSocketChannel.connect(wsUrl);

      _channel!.stream.listen(
        (message) {
          if (mounted) {
            setState(() {
              _isConnected = true;
              _isConnecting = false;
              _connectionError = false;
              _errorMessage = null;
            });

            try {
              final data = jsonDecode(message);
              final type = data['type'] as String?;

              // Skip join/leave/error system messages
              if (type == 'join' || type == 'leave' || type == 'error') {
                return;
              }

              final content = data['content'] as String?;
              final sender = data['sender'] as String?;

              if (content != null && content.trim().isNotEmpty) {
                // Parse timestamp from WebSocket message
                DateTime? timestamp;
                final timestampStr = data['timestamp'] ?? '';
                
                if (timestampStr != null && timestampStr.toString().isNotEmpty) {
                  timestamp = DateTime.tryParse(timestampStr.toString());
                  
                  // If parsing failed, try milliseconds since epoch
                  if (timestamp == null) {
                    final ms = int.tryParse(timestampStr.toString());
                    if (ms != null) {
                      timestamp = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
                    }
                  }
                  
                  // Convert UTC timestamp to local time for display
                  if (timestamp != null) {
                    // If timestamp string ends with 'Z' or is marked as UTC, convert to local
                    if (timestampStr.toString().endsWith('Z') || timestamp.isUtc) {
                      timestamp = timestamp.toLocal();
                    }
                  }
                }
                
                // Use current time as fallback and ensure non-null
                final messageTimestamp = timestamp ?? DateTime.now();
                
                final msgSender = sender == 'receptionist' ? 'reception' : 'me';

                // Check if message already exists (avoid duplicates)
                final isDuplicate = _messages.any((m) =>
                    m['text'] == content &&
                    m['sender'] == msgSender &&
                    (m['timestamp'] as DateTime)
                            .difference(messageTimestamp)
                            .abs()
                            .inSeconds <
                        2);

                if (!isDuplicate) {
                  _messages.add({
                    'text': content,
                    'sender': msgSender,
                    'timestamp': messageTimestamp,
                  });
                  _scrollToBottom();
                }
              }
            } catch (e) {
              // If JSON parsing fails, try as plain text
              final text = message.toString().trim();
              if (text.isNotEmpty) {
                _messages.add({
                  'text': text,
                  'sender': 'reception',
                  'timestamp': DateTime.now(),
                });
                _scrollToBottom();
              }
            }
          }
        },
        onError: (error) {
          if (mounted) {
            setState(() {
              _isConnected = false;
              _isConnecting = false;
              _connectionError = true;
              String errorMsg = 'Connection error';

              if (error.toString().contains('Failed host lookup') ||
                  error.toString().contains('SocketException')) {
                errorMsg = 'No internet connection. Please check your network.';
              } else if (error.toString().contains('Connection refused')) {
                errorMsg = 'Cannot connect to server. Please try again later.';
              } else {
                errorMsg = 'Connection error: ${error.toString()}';
              }

              _errorMessage = errorMsg;
              _messages.add({
                'text': errorMsg,
                'sender': 'system',
                'timestamp': DateTime.now(),
              });
            });
            _scrollToBottom();
          }
        },
        onDone: () {
          if (mounted) {
            setState(() {
              _isConnected = false;
              _isConnecting = false;
              if (!_connectionError) {
                _messages.add({
                  'text': 'Connection closed',
                  'sender': 'system',
                  'timestamp': DateTime.now(),
                });
              }
            });
          }
        },
        cancelOnError: false,
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _isConnected = false;
          _isConnecting = false;
          _connectionError = true;
          String errorMsg = 'Failed to connect';

          if (e.toString().contains('Failed host lookup') ||
              e.toString().contains('SocketException')) {
            errorMsg = 'No internet connection. Please check your network.';
          } else {
            errorMsg = 'Failed to connect: ${e.toString()}';
          }

          _errorMessage = errorMsg;
          _messages.add({
            'text': errorMsg,
            'sender': 'system',
            'timestamp': DateTime.now(),
          });
        });
      }
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  void dispose() {
    _channel?.sink.close();
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _sendMessage() {
    if (_controller.text.trim().isEmpty) return;

    if (_channel == null || !_isConnected) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Not connected. Please check your connection.'),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    try {
      final message = _controller.text.trim();

      // Use server's expected message format (minimal - server will fill in the rest)
      final messagePayload = {
        'type': 'message',
        'content': message,
      };

      print('Customer sending message: ${jsonEncode(messagePayload)}');
      _channel!.sink.add(jsonEncode(messagePayload));

      // Don't optimistically append the message here — the server echoes it
      // back over the WebSocket and the inbound handler renders it. Adding
      // locally + relying on a timestamp-based dedupe on echo was racy when
      // the server's RFC3339 timestamps and the device clock weren't in lockstep,
      // which is what produced the visible double-bubbles.

      _controller.clear();
      _scrollToBottom();
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to send message: ${e.toString()}'),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  String _formatTime(DateTime dateTime) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final messageDate = DateTime(dateTime.year, dateTime.month, dateTime.day);
    
    // Calculate difference in days
    final daysDifference = today.difference(messageDate).inDays;
    
    // Format time as HH:mm
    final timeStr = '${dateTime.hour.toString().padLeft(2, '0')}:${dateTime.minute.toString().padLeft(2, '0')}';
    
    if (daysDifference == 0) {
      // Today - just show time
      return timeStr;
    } else if (daysDifference == 1) {
      // Yesterday
      return 'Yesterday $timeStr';
    } else if (daysDifference < 7) {
      // Within a week - show day name
      final weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      return '${weekdays[dateTime.weekday - 1]} $timeStr';
    } else {
      // Older - show date
      return '${dateTime.day}/${dateTime.month}/${dateTime.year} $timeStr';
    }
  }

  @override
  Widget build(BuildContext context) {
    // Reception and Restaurant threads share the same UI; only the header
    // accent, icon, and label change so guests can tell them apart.
    final isRestaurant = widget.isRestaurant;
    final accent =
        isRestaurant ? const Color(0xFFE07A23) : const Color(0xFF06A77D);
    final headerIcon =
        isRestaurant ? Icons.restaurant_menu : Icons.support_agent;
    final headerTitle = isRestaurant ? 'Restaurant' : 'Reception';
    return Scaffold(
      backgroundColor: const Color(0xFFF8F9FA),
      appBar: AppBar(
        elevation: 0,
        backgroundColor: accent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        title: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: Colors.white,
              child: Icon(
                headerIcon,
                color: accent,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  headerTitle,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  _isConnected
                      ? 'Online'
                      : (_connectionError
                          ? 'Offline'
                          : (_isConnecting ? 'Connecting...' : 'Disconnected')),
                  style: TextStyle(
                    color:
                        _isConnected ? Colors.white70 : const Color(0xFFFFB74D),
                    fontSize: 12,
                    fontWeight: FontWeight.normal,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          // Messages List
          Expanded(
            child: _isConnecting
                ? const Center(
                    child: CircularProgressIndicator(),
                  )
                : _messages.isEmpty && _connectionError
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(24),
                              decoration: BoxDecoration(
                                color: Colors.red.withOpacity(0.1),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.error_outline,
                                size: 64,
                                color: Colors.red,
                              ),
                            ),
                            const SizedBox(height: 24),
                            const Text(
                              'Connection Failed',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF1A1A2E),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 32),
                              child: Text(
                                _errorMessage ??
                                    'Unable to connect to reception. Please check your internet connection.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 14,
                                  color: Colors.grey[600],
                                ),
                              ),
                            ),
                            const SizedBox(height: 24),
                            ElevatedButton.icon(
                              onPressed: () {
                                setState(() {
                                  _connectionError = false;
                                  _errorMessage = null;
                                  _messages.clear();
                                });
                                _initializeChat();
                              },
                              icon: const Icon(Icons.refresh),
                              label: const Text('Retry Connection'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF06A77D),
                                foregroundColor: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      )
                    : _messages.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(24),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF06A77D)
                                        .withOpacity(0.1),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.chat_bubble_outline,
                                    size: 64,
                                    color: Color(0xFF06A77D),
                                  ),
                                ),
                                const SizedBox(height: 24),
                                const Text(
                                  'Start a conversation',
                                  style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF1A1A2E),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Send a message to reception',
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: Colors.grey[600],
                                  ),
                                ),
                              ],
                            ),
                          )
                        : ListView.builder(
                            controller: _scrollController,
                            padding: const EdgeInsets.all(16),
                            itemCount: _messages.length,
                            itemBuilder: (context, index) {
                              final message = _messages[index];
                              final isMe = message['sender'] == 'me';
                              final isSystem = message['sender'] == 'system';

                              if (isSystem) {
                                return Center(
                                  child: Container(
                                    margin:
                                        const EdgeInsets.symmetric(vertical: 8),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.grey[200],
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: Text(
                                      message['text'],
                                      style: TextStyle(
                                        color: Colors.grey[700],
                                        fontSize: 12,
                                        fontStyle: FontStyle.italic,
                                      ),
                                    ),
                                  ),
                                );
                              }

                              return Align(
                                alignment: isMe
                                    ? Alignment.centerRight
                                    : Alignment.centerLeft,
                                child: Container(
                                  margin: const EdgeInsets.only(bottom: 12),
                                  constraints: BoxConstraints(
                                    maxWidth:
                                        MediaQuery.of(context).size.width *
                                            0.75,
                                  ),
                                  child: Column(
                                    crossAxisAlignment: isMe
                                        ? CrossAxisAlignment.end
                                        : CrossAxisAlignment.start,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 20,
                                          vertical: 12,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isMe
                                              ? const Color(0xFF06A77D)
                                              : Colors.white,
                                          borderRadius: BorderRadius.only(
                                            topLeft: const Radius.circular(20),
                                            topRight: const Radius.circular(20),
                                            bottomLeft:
                                                Radius.circular(isMe ? 20 : 4),
                                            bottomRight:
                                                Radius.circular(isMe ? 4 : 20),
                                          ),
                                          boxShadow: [
                                            BoxShadow(
                                              color: Colors.black
                                                  .withOpacity(0.05),
                                              blurRadius: 8,
                                              offset: const Offset(0, 2),
                                            ),
                                          ],
                                        ),
                                        child: Text(
                                          message['text'],
                                          style: TextStyle(
                                            color: isMe
                                                ? Colors.white
                                                : Colors.black87,
                                            fontSize: 15,
                                            height: 1.4,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Padding(
                                        padding: EdgeInsets.only(
                                          left: isMe ? 0 : 12,
                                          right: isMe ? 12 : 0,
                                        ),
                                        child: Text(
                                          _formatTime(message['timestamp']),
                                          style: TextStyle(
                                            color: Colors.grey[500],
                                            fontSize: 11,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
          ),

          // Input Area
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.05),
                  blurRadius: 10,
                  offset: const Offset(0, -2),
                ),
              ],
            ),
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8F9FA),
                          borderRadius: BorderRadius.circular(30),
                          border: Border.all(
                            color: Colors.grey[300]!,
                            width: 1,
                          ),
                        ),
                        child: TextField(
                          controller: _controller,
                          decoration: const InputDecoration(
                            hintText: 'Type your message...',
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 12,
                            ),
                          ),
                          maxLines: null,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _sendMessage(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF06A77D),
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF06A77D).withOpacity(0.4),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: _sendMessage,
                          borderRadius: BorderRadius.circular(30),
                          child: const Padding(
                            padding: EdgeInsets.all(14),
                            child: Icon(
                              Icons.send,
                              color: Colors.white,
                              size: 24,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
